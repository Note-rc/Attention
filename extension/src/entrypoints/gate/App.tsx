import { useEffect, useMemo, useRef, useState } from 'react'
import { browser } from 'wxt/browser'
import { goalLength } from '@/core/fsm'
import type { GateInfo } from '@/engine/messages'
import { send } from '@/engine/messages'
import { buildPageUrl, parsePageParams, safeHttpUrl } from '@/engine/pageUrl'
import { errorText } from '@/ui/errors'
import { formatMinutes, shortUrl } from '@/ui/format'
import Logo from '@/ui/Logo'

type Mode = 'time' | 'goal'

const ENDED_TEXT: Record<string, { text: string; cls: string }> = {
  completed: { text: '上一个目标已完成,做得好。如果还要继续,请重新设定。', cls: 'banner-ok' },
  abandoned: { text: '上一个目标已放弃。想继续的话,重新写下这次要做什么。', cls: 'banner-warn' },
}

export default function App() {
  const params = useMemo(() => parsePageParams(location.href), [])
  const target = useMemo(() => safeHttpUrl(params.url), [params.url])
  const ruleId = params.ruleId ?? ''
  const ended = params.extra.get('ended')

  const [info, setInfo] = useState<GateInfo | null>(null)
  const [missing, setMissing] = useState(false)
  const [mode, setMode] = useState<Mode>('time')
  const [duration, setDuration] = useState(15)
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
      if (res.decision === 'block') {
        const blocked = browser.runtime.getURL('/blocked.html' as '/gate.html')
        return location.replace(buildPageUrl(blocked, ruleId, params.url))
      }
      setInfo(res.info)
      setMode(res.info.mode === 'goal' ? 'goal' : 'time')
      setDuration(res.info.defaultDurationMin)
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
    const res =
      mode === 'time'
        ? await send({ type: 'session:startTime', ruleId, durationMin: duration })
        : await send({ type: 'session:startGoal', ruleId, goalText: goal.trim(), intervalMin: interval })
    if (res.ok) return goTo(target ?? `https://${info.host}/`)
    setBusy(false)
    setError(errorText(res))
  }

  if (missing) {
    return (
      <div className="page">
        <div className="card stack center">
          <Logo size={44} />
          <h2>链接已失效</h2>
          <p className="muted">没有找到要打开的网址,请直接在地址栏重新输入。</p>
        </div>
      </div>
    )
  }

  if (!info) return <div className="page muted">加载中…</div>

  const goalOk = goalLength(goal) >= info.goalMinLength
  const canStart = mode === 'time' ? true : goalOk

  return (
    <div className="page">
      <div className="card stack">
        <Logo size={44} />
        <div className="stack-sm">
          <div className="row-between">
            <span className="badge badge-primary">{info.ruleName}</span>
            {info.todayCount > 0 && (
              <span className="small muted">
                今天已打开 {info.todayCount} 次 · {formatMinutes(info.todayMinutes)}
              </span>
            )}
          </div>
          <h1>先停一下</h1>
          <p className="muted">
            准备打开 <b>{target ? shortUrl(target) : info.host}</b>
          </p>
        </div>

        {ended && ENDED_TEXT[ended] && <div className={`banner ${ENDED_TEXT[ended].cls}`}>{ENDED_TEXT[ended].text}</div>}

        {info.mode === 'ask' && (
          <div className="seg" role="tablist">
            <button type="button" aria-pressed={mode === 'time'} onClick={() => setMode('time')}>
              时间控制
            </button>
            <button type="button" aria-pressed={mode === 'goal'} onClick={() => setMode('goal')}>
              计划目标
            </button>
          </div>
        )}

        {mode === 'time' ? (
          <div className="stack-sm">
            <h3>这次打算看多久?</h3>
            <div className="chips">
              {info.durationOptionsMin.map((m) => (
                <button key={m} type="button" className="chip" aria-pressed={duration === m} onClick={() => setDuration(m)}>
                  {formatMinutes(m)}
                </button>
              ))}
            </div>
            <p className="small muted">时间一到页面会被拦截,不能续时。</p>
          </div>
        ) : (
          <div className="stack">
            <label className="field">
              这次打开是为了做什么?
              <textarea
                autoFocus
                value={goal}
                maxLength={140}
                placeholder="例如:查一下 React 19 的 use 用法,看完就走"
                onChange={(e) => setGoal(e.target.value)}
              />
              <span className="hint">
                至少 {info.goalMinLength} 个字 · 已写 {goalLength(goal)}
              </span>
            </label>
            <div className="stack-sm">
              <h3>每隔多久问我一次是否完成?</h3>
              <div className="chips">
                {info.checkInOptionsMin.map((m) => (
                  <button key={m} type="button" className="chip" aria-pressed={interval === m} onClick={() => setIntervalMin(m)}>
                    {formatMinutes(m)}
                  </button>
                ))}
              </div>
            </div>
          </div>
        )}

        {error && <div className="banner banner-danger">{error}</div>}

        <div className="stack-sm">
          <button type="button" className="btn btn-primary btn-block" disabled={!canStart || busy} onClick={start}>
            {mode === 'time' ? `开始,限时 ${formatMinutes(duration)}` : '开始'}
          </button>
          <button type="button" className="btn btn-ghost btn-block" onClick={closeTab}>
            算了,不看了
          </button>
        </div>
      </div>
    </div>
  )
}
