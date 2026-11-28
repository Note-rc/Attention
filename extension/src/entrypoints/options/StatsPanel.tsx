import { useMemo, useState } from 'react'
import { usedMs } from '@/core/fsm'
import type { Session } from '@/core/types'
import type { AppState } from '@/engine/types'
import { STATUS_BADGE, STATUS_LABEL, formatDateTime, formatMinutes } from '@/ui/format'
import { dailyBuckets, totalsOf, withinDays } from '@/ui/stats'

const RANGES = [
  { days: 1, label: '今天' },
  { days: 7, label: '近 7 天' },
  { days: 30, label: '近 30 天' },
]

export default function StatsPanel({ state }: { state: AppState }) {
  const [days, setDays] = useState(7)
  const now = Date.now()
  const tz = -new Date().getTimezoneOffset()

  const all = useMemo(() => {
    const active = Object.values(state.runtime)
      .map((r) => r.session)
      .filter((s): s is Session => !!s && s.status === 'active')
    return [...state.sessions, ...active]
  }, [state.sessions, state.runtime])

  const ruleName = (id: string) => state.rules.find((r) => r.id === id)?.name ?? '(已删除)'
  const inRange = useMemo(() => withinDays(all, now, tz, days), [all, now, tz, days])
  const totals = totalsOf(inRange, now)
  const buckets = dailyBuckets(all, now, tz, Math.min(days, 14))
  const maxMinutes = Math.max(1, ...buckets.map((b) => b.minutes))

  const perRule = useMemo(() => {
    const ids = [...new Set(inRange.map((s) => s.ruleId))]
    return ids
      .map((id) => ({ id, ...totalsOf(inRange.filter((s) => s.ruleId === id), now) }))
      .sort((a, b) => b.minutes - a.minutes)
  }, [inRange, now])

  const recent = [...inRange].sort((a, b) => b.startedAt - a.startedAt).slice(0, 30)
  const rate = totals.goalTotal > 0 ? `${Math.round((totals.goalDone / totals.goalTotal) * 100)}%` : '—'

  return (
    <div className="stack">
      <div className="seg" style={{ maxWidth: 320 }}>
        {RANGES.map((r) => (
          <button type="button" key={r.days} aria-pressed={days === r.days} onClick={() => setDays(r.days)}>
            {r.label}
          </button>
        ))}
      </div>

      <div className="metrics">
        <div className="metric">
          <span className="muted small">打开次数</span>
          <b>{totals.count}</b>
        </div>
        <div className="metric">
          <span className="muted small">总用时</span>
          <b>{totals.minutes === 0 && totals.count > 0 ? '不到 1 分钟' : formatMinutes(totals.minutes)}</b>
        </div>
        <div className="metric">
          <span className="muted small">目标完成率</span>
          <b>{rate}</b>
          <span className="muted small">
            {totals.goalDone} / {totals.goalTotal}
          </span>
        </div>
        <div className="metric">
          <span className="muted small">超时被拦截</span>
          <b>{totals.expired}</b>
        </div>
      </div>

      {days > 1 && (
        <div className="panel stack">
          <h3>每日用时</h3>
          <div className="bars">
            {buckets.map((b) => (
              <div className="bar" key={b.day} title={`${b.day}:${formatMinutes(b.minutes)},${b.count} 次`}>
                <span className="small muted">{b.minutes}</span>
                <i style={{ height: `${(b.minutes / maxMinutes) * 80}%` }} />
                <span className="small muted">{b.day.slice(5)}</span>
              </div>
            ))}
          </div>
        </div>
      )}

      {perRule.length > 0 && (
        <div className="panel stack">
          <h3>各规则</h3>
          <table>
            <thead>
              <tr>
                <th>规则</th>
                <th>次数</th>
                <th>用时</th>
                <th>目标完成</th>
                <th>超时</th>
              </tr>
            </thead>
            <tbody>
              {perRule.map((r) => (
                <tr key={r.id}>
                  <td>{ruleName(r.id)}</td>
                  <td>{r.count}</td>
                  <td>{formatMinutes(r.minutes)}</td>
                  <td>{r.goalTotal > 0 ? `${r.goalDone} / ${r.goalTotal}` : '—'}</td>
                  <td>{r.expired}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <div className="panel stack">
        <h3>最近的会话</h3>
        {recent.length === 0 ? (
          <p className="muted">这段时间还没有记录。</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>开始</th>
                <th>规则</th>
                <th>内容</th>
                <th>用时</th>
                <th>结果</th>
              </tr>
            </thead>
            <tbody>
              {recent.map((s) => (
                <tr key={s.id}>
                  <td className="mono">{formatDateTime(s.startedAt)}</td>
                  <td>{ruleName(s.ruleId)}</td>
                  <td>{s.mode === 'goal' ? s.goalText : s.emergency ? '紧急解锁' : '时间控制'}</td>
                  <td>{formatMinutes(Math.max(1, Math.round(usedMs(s, now) / 60000)))}</td>
                  <td>
                    <span className={`badge ${STATUS_BADGE[s.status]}`}>{STATUS_LABEL[s.status]}</span>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </div>
    </div>
  )
}
