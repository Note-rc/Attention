import { useEffect, useMemo, useRef, useState } from 'react'
import { browser } from 'wxt/browser'
import { goalLength } from '@/core/fsm'
import type { GateInfo } from '@/engine/messages'
import { send } from '@/engine/messages'
import { parsePageParams, safeHttpUrl } from '@/engine/pageUrl'
import { t } from '@/i18n'
import { errorText } from '@/ui/errors'
import { formatMinutes, shortUrl } from '@/ui/format'
import Logo from '@/ui/Logo'

export default function App() {
  const params = useMemo(() => parsePageParams(location.href), [])
  const target = useMemo(() => safeHttpUrl(params.url), [params.url])
  const ruleId = params.ruleId ?? ''
  const ended = params.extra.get('ended')

  const [info, setInfo] = useState<GateInfo | null>(null)
  const [missing, setMissing] = useState(false)
  const [goal, setGoal] = useState('')
  const [interval, setIntervalMin] = useState(15)
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const opened = useRef(false)

  const goTo = (url: string | null) => {
    if (url) location.replace(url)
    else setMissing(true)
  }

  useEffect(() => {
    // StrictMode 下 effect 会跑两次,gate:open 带副作用(会补发 open 事件),只发一次
    if (opened.current) return
    opened.current = true
    if (!ruleId) {
      setMissing(true)
      return
    }
    send({ type: 'gate:open', ruleId }).then((res) => {
      if (res.decision === 'allow' || res.decision === 'none') return goTo(target)
      setInfo(res.info)
      setIntervalMin(res.info.defaultCheckInMin)
    })
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [])

  const closeTab = async () => {
    const tab = await browser.tabs.getCurrent()
    if (tab?.id !== undefined) await browser.tabs.remove(tab.id)
    else window.close()
  }

  const start = async () => {
    if (busy || !info) return
    setBusy(true)
    setError('')
    // 把要打开的网址一并带上,会话里会记下是哪个网站触发的,统计里按它展示
    const res = await send({
      type: 'session:startGoal',
      ruleId,
      goalText: goal.trim(),
      intervalMin: interval,
      url: target ?? undefined,
    })
    if (res.ok) return goTo(target ?? `https://${info.host}/`)
    setBusy(false)
    setError(errorText(res))
  }

  if (missing) {
    return (
      <div className="page">
        <div className="card stack center">
          <Logo size={44} />
          <h2>{t('gate.invalidTitle')}</h2>
          <p className="muted">{t('gate.invalidBody')}</p>
        </div>
      </div>
    )
  }

  if (!info) return <div className="page muted">{t('common.loading')}</div>

  const canStart = goalLength(goal) >= info.goalMinLength

  return (
    <div className="page">
      <div className="card stack">
        <Logo size={44} />
        <p className="small muted">{t('gate.motto')}</p>
        <div className="stack-sm">
          <div className="row-between">
            <span className="badge badge-primary">{info.ruleName}</span>
            {info.todayTotalCount > 0 && (
              <span className="small muted">
                {t('gate.todayStat', { count: info.todayTotalCount, time: formatMinutes(info.todayTotalMinutes) })}
              </span>
            )}
          </div>
          <h1>{t('gate.title')}</h1>
          <p className="muted">
            {t('gate.opening')} <b>{target ? shortUrl(target) : info.host}</b>
          </p>
        </div>

        {ended === 'ended' && <div className="banner">{t('gate.ended')}</div>}

        <div className="stack">
          <label className="field">
            {t('gate.goalLabel')}
            <textarea autoFocus value={goal} maxLength={140} onChange={(e) => setGoal(e.target.value)} />
            <span className="hint">{t('gate.goalHint', { min: info.goalMinLength, len: goalLength(goal) })}</span>
          </label>
          <div className="stack-sm">
            <h3>{t('gate.intervalQ')}</h3>
            <div className="chips">
              {info.checkInOptionsMin.map((m) => (
                <button key={m} type="button" className="chip" aria-pressed={interval === m} onClick={() => setIntervalMin(m)}>
                  {formatMinutes(m)}
                </button>
              ))}
            </div>
          </div>
        </div>

        {error && <div className="banner banner-danger">{error}</div>}

        <div className="stack-sm">
          <button type="button" className="btn btn-primary btn-block" disabled={!canStart || busy} onClick={start}>
            {t('gate.start')}
          </button>
          <button type="button" className="btn btn-ghost btn-block" onClick={closeTab}>
            {t('gate.leave')}
          </button>
        </div>
      </div>
    </div>
  )
}
