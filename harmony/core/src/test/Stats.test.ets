import { describe, it, expect } from '@ohos/hypium'
import { GuardRule, Session, createDefaultRule, dailyBuckets, perRuleTotals, totalsOf, withinDays } from '../../Index'

// 统计:汇总、按日分桶、最近 N 天过滤、按规则分组

const MIN = 60000
const DAY = 86400000
// 2026-12-07 12:00 UTC
const NOW = Date.UTC(2026, 11, 7, 12, 0, 0)

function session(id: string, ruleId: string, startedAt: number, minutes: number, status: 'active' | 'ended' | 'expired' = 'ended'): Session {
  const s: Session = {
    id: id,
    ruleId: ruleId,
    mode: 'time',
    startedAt: startedAt,
    checkIns: [],
    status: status,
    deviceId: 'dev-test',
    schemaVersion: 1,
    updatedAt: startedAt,
    deleted: false,
  }
  if (status !== 'active') s.endedAt = startedAt + minutes * MIN
  return s
}

function rule(id: string, name: string): GuardRule {
  return createDefaultRule(id, 'dev-test', 0, name)
}

export default function statsTest(): void {
  describe('totalsOf', () => {
    it('空列表全为 0', 0, () => {
      const t = totalsOf([], NOW)
      expect(t.count).assertEqual(0)
      expect(t.minutes).assertEqual(0)
      expect(t.expired).assertEqual(0)
    })

    it('汇总次数、分钟与超时拦截次数', 0, () => {
      const t = totalsOf([session('a', 'r1', NOW - 3 * MIN, 10), session('b', 'r1', NOW - 2 * MIN, 5, 'expired')], NOW)
      expect(t.count).assertEqual(2)
      expect(t.minutes).assertEqual(15)
      expect(t.expired).assertEqual(1)
    })

    it('扣除离开的时间;进行中的会话按 now 计时', 0, () => {
      const left = session('a', 'r1', NOW - 30 * MIN, 20)
      left.awayMs = 8 * MIN
      expect(totalsOf([left], NOW).minutes).assertEqual(12)
      const running = session('b', 'r1', NOW - 7 * MIN, 0, 'active')
      expect(totalsOf([running], NOW).minutes).assertEqual(7)
    })

    it('分钟数四舍五入', 0, () => {
      expect(totalsOf([session('a', 'r1', NOW - MIN, 0)], NOW).minutes).assertEqual(0)
      const half = session('b', 'r1', NOW, 0)
      half.endedAt = NOW + 90000
      expect(totalsOf([half], NOW).minutes).assertEqual(2)
    })

    it('按使用量计时的会话按额度封顶', 0, () => {
      const s = session('a', 'r1', NOW - 60 * MIN, 50, 'expired')
      s.usageQuotaMin = 5
      expect(totalsOf([s], NOW).minutes).assertEqual(5)
    })
  })

  describe('dailyBuckets / withinDays', () => {
    it('最近 3 天按日期升序,没有数据补零', 0, () => {
      const buckets = dailyBuckets([session('a', 'r1', NOW - 2 * DAY, 10), session('b', 'r1', NOW, 20)], NOW, 0, 3)
      expect(buckets.map((b) => b.day).join(',')).assertEqual('2026-12-05,2026-12-06,2026-12-07')
      expect(buckets.map((b) => b.minutes).join(',')).assertEqual('10,0,20')
      expect(buckets.map((b) => b.count).join(',')).assertEqual('1,0,1')
    })

    it('窗口之外的会话不计入', 0, () => {
      const buckets = dailyBuckets([session('a', 'r1', NOW - 10 * DAY, 10)], NOW, 0, 3)
      expect(buckets.map((b) => b.count).join(',')).assertEqual('0,0,0')
    })

    it('按设备时区划分日期', 0, () => {
      // UTC 20:00 在东八区已是次日 04:00
      const at = Date.UTC(2026, 11, 6, 20, 0, 0)
      const buckets = dailyBuckets([session('a', 'r1', at, 10)], NOW, 480, 2)
      expect(buckets.map((b) => b.day).join(',')).assertEqual('2026-12-06,2026-12-07')
      expect(buckets.map((b) => b.count).join(',')).assertEqual('0,1')
    })

    it('withinDays 只保留最近 N 天内开始的会话', 0, () => {
      const list = [session('old', 'r1', NOW - 5 * DAY, 1), session('mid', 'r1', NOW - DAY, 1), session('now', 'r1', NOW, 1)]
      expect(withinDays(list, NOW, 0, 2).map((s) => s.id).join(',')).assertEqual('mid,now')
      expect(withinDays(list, NOW, 0, 1).map((s) => s.id).join(',')).assertEqual('now')
      expect(withinDays(list, NOW, 0, 7).length).assertEqual(3)
    })
  })

  describe('perRuleTotals', () => {
    it('按规则分组,用时多的在前,同分比次数', 0, () => {
      const rules = [rule('r1', '短视频'), rule('r2', '社交'), rule('r3', '游戏')]
      const list = [
        session('a', 'r1', NOW - 3 * MIN, 5),
        session('b', 'r2', NOW - 2 * MIN, 30),
        session('c', 'r3', NOW - MIN, 2),
        session('d', 'r3', NOW - MIN, 3),
      ]
      const groups = perRuleTotals(list, rules, NOW)
      // 短视频 5 分钟 1 次,游戏 2+3=5 分钟 2 次:同分时次数多的在前
      expect(groups.map((g) => g.name).join(',')).assertEqual('社交,游戏,短视频')
      expect(groups[0].totals.minutes).assertEqual(30)
      expect(groups[1].ruleId).assertEqual('r3')
      expect(groups[1].totals.count).assertEqual(2)
    })

    it('规则已被移除时名称为空串', 0, () => {
      const groups = perRuleTotals([session('a', 'gone', NOW - MIN, 1)], [], NOW)
      expect(groups.length).assertEqual(1)
      expect(groups[0].name).assertEqual('')
    })
  })
}
