import { DAY_MS, MINUTE_MS } from './Constants'
import { localDayKey, usedMs } from './Fsm'
import { GuardRule, Session } from './Types'

// 统计(ArkTS 严格模式),与 Android Stats.kt / Chrome stats.ts 一致。
// 鸿蒙拿不到应用名,所以分组按规则名展示(perRuleTotals),没有 perTargetTotals。

/**
 * count: 打开次数(会话数)
 * minutes: 总使用分钟数
 * expired: 超时被拦截的次数
 */
export interface Totals {
  count: number
  minutes: number
  expired: number
}

/**
 * day: 本地日期(YYYY-MM-DD)
 * minutes: 当天总使用分钟数
 * count: 当天打开次数
 */
export interface DayBucket {
  day: string
  minutes: number
  count: number
}

/**
 * ruleId: 规则 ID
 * name: 规则名称;规则已被彻底移除时为空串
 * totals: 这条规则的汇总
 */
export interface RuleTotals {
  ruleId: string
  name: string
  totals: Totals
}

/**
 * 汇总一组会话。进行中的会话按 now 计时
 * sessions: 会话
 * now: 当前时间戳
 */
export function totalsOf(sessions: Session[], now: number): Totals {
  let count = 0
  let ms = 0
  let expired = 0
  for (const s of sessions) {
    count++
    ms += usedMs(s, now)
    if (s.status === 'expired') expired++
  }
  return { count: count, minutes: Math.round(ms / MINUTE_MS), expired: expired }
}

/**
 * 最近 days 天(含今天)每天的使用情况,按日期从早到晚排列,没有数据的日期补零
 * sessions: 会话
 * now: 当前时间戳
 * tzOffsetMin: 设备时区偏移分钟数
 * days: 天数
 */
export function dailyBuckets(sessions: Session[], now: number, tzOffsetMin: number, days: number): DayBucket[] {
  const order: string[] = []
  const ms: Record<string, number> = {}
  const counts: Record<string, number> = {}
  for (let i = days - 1; i >= 0; i--) {
    const day = localDayKey(now - i * DAY_MS, tzOffsetMin)
    if (ms[day] === undefined) {
      ms[day] = 0
      counts[day] = 0
      order.push(day)
    }
  }
  for (const s of sessions) {
    const day = localDayKey(s.startedAt, tzOffsetMin)
    if (ms[day] === undefined) continue
    counts[day] = counts[day] + 1
    ms[day] = ms[day] + usedMs(s, now)
  }
  const out: DayBucket[] = []
  for (const day of order) {
    out.push({ day: day, minutes: Math.round(ms[day] / MINUTE_MS), count: counts[day] })
  }
  return out
}

/**
 * 取开始时间在最近 days 天内(含今天)的会话
 * sessions: 会话
 * now: 当前时间戳
 * tzOffsetMin: 设备时区偏移分钟数
 * days: 天数
 */
export function withinDays(sessions: Session[], now: number, tzOffsetMin: number, days: number): Session[] {
  const first = localDayKey(now - (days - 1) * DAY_MS, tzOffsetMin)
  const out: Session[] = []
  for (const s of sessions) {
    if (localDayKey(s.startedAt, tzOffsetMin) >= first) out.push(s)
  }
  return out
}

/**
 * 按规则分组汇总,用时多的排前面(时长相同按次数,再相同保持首次出现的顺序)。
 * 规则名取自 rules;规则已不存在时名称为空串。
 * sessions: 会话
 * rules: 规则,用来查名称
 * now: 当前时间戳
 */
export function perRuleTotals(sessions: Session[], rules: GuardRule[], now: number): RuleTotals[] {
  const order: string[] = []
  const groups: Record<string, Session[]> = {}
  for (const s of sessions) {
    if (groups[s.ruleId] === undefined) {
      groups[s.ruleId] = []
      order.push(s.ruleId)
    }
    groups[s.ruleId].push(s)
  }
  const out: RuleTotals[] = []
  for (const ruleId of order) {
    let name = ''
    for (const rule of rules) {
      if (rule.id === ruleId) {
        name = rule.name
        break
      }
    }
    out.push({ ruleId: ruleId, name: name, totals: totalsOf(groups[ruleId], now) })
  }
  // Array.prototype.sort 在 ArkTS 里是稳定的,同分保持首次出现的顺序
  out.sort((a: RuleTotals, b: RuleTotals) => {
    if (b.totals.minutes !== a.totals.minutes) return b.totals.minutes - a.totals.minutes
    return b.totals.count - a.totals.count
  })
  return out
}
