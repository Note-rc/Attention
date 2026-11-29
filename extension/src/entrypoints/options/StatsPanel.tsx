import { Fragment, useMemo, useState } from 'react'
import { usedMs } from '@/core/fsm'
import type { Session } from '@/core/types'
import type { AppState } from '@/engine/types'
import { t } from '@/i18n'
import { STATUS_BADGE, formatDateTime, formatMinutes, statusLabel } from '@/ui/format'
import { dailyBuckets, perTargetTotals, targetNameOf, totalsOf, withinDays } from '@/ui/stats'

const RANGES = [
  { days: 1, key: 'stats.range.today' },
  { days: 7, key: 'stats.range.7' },
  { days: 30, key: 'stats.range.30' },
] as const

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

  const ruleName = (id: string) => state.rules.find((r) => r.id === id)?.name ?? t('stats.deleted')
  const inRange = useMemo(() => withinDays(all, now, tz, days), [all, now, tz, days])
  const totals = totalsOf(inRange, now)
  const buckets = dailyBuckets(all, now, tz, Math.min(days, 14))
  const maxMinutes = Math.max(1, ...buckets.map((b) => b.minutes))

  // 每条规则下面再按网站拆开,这样能看到时间具体花在了哪个域名上
  const perRule = useMemo(() => {
    const ids = [...new Set(inRange.map((s) => s.ruleId))]
    return ids
      .map((id) => {
        const list = inRange.filter((s) => s.ruleId === id)
        const sites = perTargetTotals(list, now)
        // 只有一个“未记录”分组时拆分没有意义,留空
        const showSites = sites.some((x) => x.key !== '')
        return { id, ...totalsOf(list, now), sites: showSites ? sites : [] }
      })
      .sort((a, b) => b.minutes - a.minutes)
  }, [inRange, now])

  const recent = [...inRange].sort((a, b) => b.startedAt - a.startedAt).slice(0, 30)

  // 一句话回顾:这段时间的注意力给了谁、最多给了哪个网站(没记录网站的旧会话不参与“最多”)
  const minutesText = (m: number) => (m === 0 ? t('fmt.underMinute') : formatMinutes(m))
  const rangeLabel = t(RANGES.find((r) => r.days === days)?.key ?? 'stats.range.7')
  const topSite = perTargetTotals(inRange, now).find((x) => x.key !== '')
  const summary =
    totals.count === 0
      ? ''
      : topSite
        ? t('stats.summary', {
            range: rangeLabel,
            time: minutesText(totals.minutes),
            site: topSite.name ?? topSite.key,
            t: minutesText(topSite.minutes),
          })
        : t('stats.summaryNoSite', { range: rangeLabel, time: minutesText(totals.minutes) })

  return (
    <div className="stack">
      <div className="seg" style={{ maxWidth: 320 }}>
        {RANGES.map((r) => (
          <button type="button" key={r.days} aria-pressed={days === r.days} onClick={() => setDays(r.days)}>
            {t(r.key)}
          </button>
        ))}
      </div>

      {summary && <p className="muted">{summary}</p>}

      <div className="metrics">
        <div className="metric">
          <span className="muted small">{t('stats.opens')}</span>
          <b>{totals.count}</b>
        </div>
        <div className="metric">
          <span className="muted small">{t('stats.totalTime')}</span>
          <b>{totals.minutes === 0 && totals.count > 0 ? t('fmt.underMinute') : formatMinutes(totals.minutes)}</b>
        </div>
        <div className="metric">
          <span className="muted small">{t('stats.expired')}</span>
          <b>{totals.expired}</b>
        </div>
      </div>

      {days > 1 && (
        <div className="panel stack">
          <h3>{t('stats.daily')}</h3>
          <div className="bars">
            {buckets.map((b) => (
              <div className="bar" key={b.day} title={t('stats.dailyTip', { day: b.day, t: formatMinutes(b.minutes), n: b.count })}>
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
          <h3>{t('stats.perRule')}</h3>
          <table>
            <thead>
              <tr>
                <th>{t('stats.col.rule')}</th>
                <th>{t('stats.col.count')}</th>
                <th>{t('stats.col.time')}</th>
                <th>{t('stats.col.expired')}</th>
              </tr>
            </thead>
            <tbody>
              {perRule.map((r) => (
                <Fragment key={r.id}>
                  <tr>
                    <td>
                      <b>{ruleName(r.id)}</b>
                    </td>
                    <td>{r.count}</td>
                    <td>{formatMinutes(r.minutes)}</td>
                    <td>{r.expired}</td>
                  </tr>
                  {r.sites.map((site) => (
                    <tr key={`${r.id}|${site.key}`} className="site-row">
                      <td className="muted" style={{ paddingLeft: 24 }}>
                        {site.name ?? t('stats.unrecorded')}
                      </td>
                      <td>{site.count}</td>
                      <td>{formatMinutes(site.minutes)}</td>
                      <td>{site.expired}</td>
                    </tr>
                  ))}
                </Fragment>
              ))}
            </tbody>
          </table>
        </div>
      )}

      <div className="panel stack">
        <h3>{t('stats.recent')}</h3>
        {recent.length === 0 ? (
          <p className="muted">{t('stats.empty')}</p>
        ) : (
          <table>
            <thead>
              <tr>
                <th>{t('stats.col.start')}</th>
                <th>{t('stats.col.site')}</th>
                <th>{t('stats.col.rulename')}</th>
                <th>{t('stats.col.content')}</th>
                <th>{t('stats.col.used')}</th>
                <th>{t('stats.col.result')}</th>
              </tr>
            </thead>
            <tbody>
              {recent.map((s) => (
                <tr key={s.id}>
                  <td className="mono">{formatDateTime(s.startedAt)}</td>
                  <td className="mono">{targetNameOf(s) ?? '—'}</td>
                  <td>{ruleName(s.ruleId)}</td>
                  <td>{s.mode === 'goal' ? s.goalText : s.emergency ? t('stats.emergency') : t('mode.time')}</td>
                  <td>{formatMinutes(Math.max(1, Math.round(usedMs(s, now) / 60000)))}</td>
                  <td>
                    <span className={`badge ${STATUS_BADGE[s.status]}`}>{statusLabel(s.status)}</span>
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
