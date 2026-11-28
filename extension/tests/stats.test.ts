import { describe, expect, it } from 'vitest'
import type { Session } from '@/core/types'
import { dailyBuckets, totalsOf, withinDays } from '@/ui/stats'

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
    status: 'completed',
    checkIns: [],
    deviceId: 'd',
    schemaVersion: 1,
    updatedAt: 0,
    deleted: false,
    ...over,
  }
}

describe('stats', () => {
  it('汇总次数、时长、目标完成率、超时与放弃', () => {
    const t = totalsOf(
      [
        session({ mode: 'goal', status: 'completed' }),
        session({ mode: 'goal', status: 'abandoned' }),
        session({ mode: 'time', status: 'expired' }),
        session({ mode: 'time', status: 'completed' }),
      ],
      NOW,
    )
    expect(t).toEqual({ count: 4, minutes: 40, goalTotal: 2, goalDone: 1, expired: 1, abandoned: 1 })
  })

  it('进行中的会话按当前时间计时,不计入完成率', () => {
    const t = totalsOf([session({ mode: 'goal', status: 'active', endedAt: undefined, startedAt: NOW - 5 * MIN })], NOW)
    expect(t).toMatchObject({ count: 1, minutes: 5, goalTotal: 0, goalDone: 0 })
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
