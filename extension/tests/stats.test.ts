import { describe, expect, it } from 'vitest'
import type { Session } from '@/core/types'
import { dailyBuckets, perTargetTotals, targetNameOf, totalsOf, withinDays } from '@/ui/stats'

const MIN = 60_000
const DAY = 86_400_000
const TZ = 480
// 2026-01-10 12:00 (UTC+8)
const NOW = Date.UTC(2026, 0, 10, 4, 0, 0)

function session(over: Partial<Session>): Session {
  return {
    id: 's',
    ruleId: 'r',
    mode: 'time',
    startedAt: NOW,
    endedAt: NOW + 10 * MIN,
    status: 'ended',
    checkIns: [],
    deviceId: 'd',
    schemaVersion: 1,
    updatedAt: 0,
    deleted: false,
    ...over,
  }
}

describe('stats', () => {
  it('汇总次数、时长和超时被拦截的次数', () => {
    const t = totalsOf(
      [
        session({ mode: 'goal', status: 'ended' }),
        session({ mode: 'goal', status: 'ended' }),
        session({ mode: 'time', status: 'expired' }),
        session({ mode: 'time', status: 'ended' }),
      ],
      NOW,
    )
    expect(t).toEqual({ count: 4, minutes: 40, expired: 1 })
  })

  it('进行中的会话按当前时间计时,不计入超时', () => {
    const t = totalsOf([session({ mode: 'goal', status: 'active', endedAt: undefined, startedAt: NOW - 5 * MIN })], NOW)
    expect(t).toMatchObject({ count: 1, minutes: 5, expired: 0 })
  })

  it('使用时长不含离开的时间', () => {
    // 开了 20 分钟,中途离开过 8 分钟
    const t = totalsOf([session({ endedAt: NOW + 20 * MIN, awayMs: 8 * MIN })], NOW)
    expect(t.minutes).toBe(12)
  })

  it('进行中且已离开的会话算到离开那一刻', () => {
    const t = totalsOf(
      [session({ mode: 'goal', status: 'active', endedAt: undefined, startedAt: NOW - 30 * MIN, leftAt: NOW - 20 * MIN, awayMs: 2 * MIN })],
      NOW,
    )
    expect(t.minutes).toBe(8)
  })

  it('按本地日期分桶并补零', () => {
    const b = dailyBuckets(
      [
        session({ startedAt: NOW, endedAt: NOW + 10 * MIN }),
        session({ startedAt: NOW - DAY, endedAt: NOW - DAY + 30 * MIN }),
        session({ startedAt: NOW - 10 * DAY }),
      ],
      NOW,
      TZ,
      3,
    )
    expect(b.map((x) => x.day)).toEqual(['2026-01-08', '2026-01-09', '2026-01-10'])
    expect(b.map((x) => x.minutes)).toEqual([0, 30, 10])
    expect(b.map((x) => x.count)).toEqual([0, 1, 1])
  })

  it('跨午夜的会话按开始时间归到开始那天', () => {
    // 23:50 (UTC+8) 开始,持续 20 分钟
    const start = Date.UTC(2026, 0, 9, 15, 50, 0)
    const b = dailyBuckets([session({ startedAt: start, endedAt: start + 20 * MIN })], NOW, TZ, 2)
    expect(b).toEqual([
      { day: '2026-01-09', minutes: 20, count: 1 },
      { day: '2026-01-10', minutes: 0, count: 0 },
    ])
  })

  it('取最近几天内的会话(含今天)', () => {
    const list = [session({ id: 'a', startedAt: NOW }), session({ id: 'b', startedAt: NOW - DAY }), session({ id: 'c', startedAt: NOW - 2 * DAY })]
    expect(withinDays(list, NOW, TZ, 1).map((s) => s.id)).toEqual(['a'])
    expect(withinDays(list, NOW, TZ, 2).map((s) => s.id)).toEqual(['a', 'b'])
  })
})

describe('按网站统计', () => {
  it('targetNameOf 优先用展示名,其次用域名,都没有为空', () => {
    expect(targetNameOf(session({ targetValue: 'bilibili.com', targetLabel: 'bilibili.com/video' }))).toBe('bilibili.com/video')
    expect(targetNameOf(session({ targetValue: 'zhihu.com' }))).toBe('zhihu.com')
    expect(targetNameOf(session({}))).toBeUndefined()
  })

  it('按网站分组汇总,用时多的在前', () => {
    const rows = perTargetTotals(
      [
        session({ targetValue: 'zhihu.com', targetLabel: 'zhihu.com' }),
        session({ targetValue: 'bilibili.com', targetLabel: 'bilibili.com', endedAt: NOW + 30 * MIN }),
        session({ targetValue: 'bilibili.com', targetLabel: 'bilibili.com', endedAt: NOW + 20 * MIN }),
      ],
      NOW,
    )
    expect(rows.map((r) => [r.key, r.name, r.count, r.minutes])).toEqual([
      ['bilibili.com', 'bilibili.com', 2, 50],
      ['zhihu.com', 'zhihu.com', 1, 10],
    ])
  })

  it('没有记录网站的旧会话单独成组', () => {
    const rows = perTargetTotals([session({ targetValue: 'zhihu.com' }), session({})], NOW)
    expect(rows).toHaveLength(2)
    expect(rows.find((r) => r.key === '')).toMatchObject({ name: undefined, count: 1 })
  })
})
