import { DAY_MS, MINUTE_MS } from '@/core/constants'
import { localDayKey, usedMs } from '@/core/fsm'
import type { Session } from '@/core/types'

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

/** 实际使用时长:不含离开的时间 */
function durationMs(s: Session, now: number): number {
  return usedMs(s, now)
}

function emptyTotals(): Totals {
  return { count: 0, minutes: 0, expired: 0 }
}

/** 汇总一组会话。进行中的会话按 now 计时 */
export function totalsOf(sessions: Session[], now: number): Totals {
  const t = emptyTotals()
  let ms = 0
  for (const s of sessions) {
    t.count++
    ms += durationMs(s, now)
    if (s.status === 'expired') t.expired++
  }
  t.minutes = Math.round(ms / MINUTE_MS)
  return t
}

/** 最近 days 天(含今天)每天的使用情况,按日期从早到晚排列,没有数据的日期补零 */
export function dailyBuckets(sessions: Session[], now: number, tzOffsetMin: number, days: number): DayBucket[] {
  const buckets = new Map<string, { ms: number; count: number }>()
  const order: string[] = []
  for (let i = days - 1; i >= 0; i--) {
    const day = localDayKey(now - i * DAY_MS, tzOffsetMin)
    if (!buckets.has(day)) {
      buckets.set(day, { ms: 0, count: 0 })
      order.push(day)
    }
  }
  for (const s of sessions) {
    const b = buckets.get(localDayKey(s.startedAt, tzOffsetMin))
    if (!b) continue
    b.count++
    b.ms += durationMs(s, now)
  }
  return order.map((day) => {
    const b = buckets.get(day) as { ms: number; count: number }
    return { day, minutes: Math.round(b.ms / MINUTE_MS), count: b.count }
  })
}

/** 取开始时间在最近 days 天内(含今天)的会话 */
export function withinDays(sessions: Session[], now: number, tzOffsetMin: number, days: number): Session[] {
  const first = localDayKey(now - (days - 1) * DAY_MS, tzOffsetMin)
  return sessions.filter((s) => localDayKey(s.startedAt, tzOffsetMin) >= first)
}

/** 会话触发时记下的网站(域名或 域名/路径),旧数据没有记录时为 undefined */
export function targetNameOf(s: Session): string | undefined {
  return s.targetLabel ?? s.targetValue
}

/**
 * key: 分组依据(targetValue,没记录时为空串)
 * name: 展示用的网站名,没记录时为 undefined
 */
export interface TargetTotals extends Totals {
  key: string
  name?: string
}

/** 按网站分组汇总,用时多的排前面;没记录网站的旧会话单独归为一组(key 为空串) */
export function perTargetTotals(sessions: Session[], now: number): TargetTotals[] {
  const groups = new Map<string, { name?: string; list: Session[] }>()
  for (const s of sessions) {
    const key = s.targetValue ?? ''
    const g = groups.get(key) ?? { name: targetNameOf(s), list: [] }
    g.list.push(s)
    groups.set(key, g)
  }
  return [...groups.entries()]
    .map(([key, g]) => ({ key, name: g.name, ...totalsOf(g.list, now) }))
    .sort((a, b) => b.minutes - a.minutes || b.count - a.count)
}
