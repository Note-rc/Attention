import { DAY_MS, MINUTE_MS } from '@/core/constants'
import { localDayKey, usedMs } from '@/core/fsm'
import type { Session } from '@/core/types'

/**
 * count: 打开次数(会话数)
 * minutes: 总使用分钟数
 * goalTotal: 已结束的目标会话数
 * goalDone: 其中完成的目标会话数
 * expired: 超时被拦截的次数
 * abandoned: 放弃的次数
 */
export interface Totals {
  count: number
  minutes: number
  goalTotal: number
  goalDone: number
  expired: number
  abandoned: number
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
  return { count: 0, minutes: 0, goalTotal: 0, goalDone: 0, expired: 0, abandoned: 0 }
}

/** 汇总一组会话。进行中的会话按 now 计时,但不计入完成率 */
export function totalsOf(sessions: Session[], now: number): Totals {
  const t = emptyTotals()
  let ms = 0
  for (const s of sessions) {
    t.count++
    ms += durationMs(s, now)
    if (s.status === 'expired') t.expired++
    if (s.status === 'abandoned') t.abandoned++
    if (s.mode === 'goal' && (s.status === 'completed' || s.status === 'abandoned')) {
      t.goalTotal++
      if (s.status === 'completed') t.goalDone++
    }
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
