import { useCallback, useEffect, useMemo, useState } from 'react'
import { browser } from 'wxt/browser'
import { send, type BlockedInfo } from '@/engine/messages'
import { parsePageParams, safeHttpUrl } from '@/engine/pageUrl'
import { errorText } from '@/ui/errors'
import { STATUS_LABEL, formatClock, formatCountdown, shortUrl } from '@/ui/format'
import { useNow } from '@/ui/hooks'
import Logo from '@/ui/Logo'

/** 摩擦解锁:点击后必须等这么多秒才能确认 */
const FRICTION_SECONDS = 10

export default function App() {
  const params = useMemo(() => parsePageParams(location.href), [])
  const target = useMemo(() => safeHttpUrl(params.url), [params.url])
  const ruleId = params.ruleId ?? ''

  const [info, setInfo] = useState<BlockedInfo | null | undefined>(undefined)
  const [confirmAt, setConfirmAt] = useState<number | null>(null)
  const [error, setError] = useState('')
  const now = useNow(500)

  const load = useCallback(() => {
    send({ type: 'blocked:info', ruleId }).then(setInfo)
  }, [ruleId])

  useEffect(() => {
    load()
  }, [load])

  const lockedUntil = info?.lockedUntil
  const locked = lockedUntil !== undefined && lockedUntil > now

  // 锁定结束的那一刻重新取一次信息,界面随之切换到“可以重新开始”
  useEffect(() => {
    if (lockedUntil !== undefined && now >= lockedUntil) load()
  }, [lockedUntil, now, load])

  const retry = () => {
    // 回到原地址:没锁定时会被带到守门页,仍在锁定则会回到这里
    if (target) location.replace(target)
  }

  const closeTab = async () => {
    const tab = await browser.tabs.getCurrent()
    if (tab?.id !== undefined) await browser.tabs.remove(tab.id)
    else window.close()
  }

  const unlock = async () => {
    const res = await send({ type: 'session:emergencyUnlock', ruleId })
    if (res.ok) return target ? location.replace(target) : undefined
    setError(errorText(res))
    setConfirmAt(null)
    load()
  }

  if (info === undefined) return <div className="page muted">加载中…</div>
  if (info === null) {
    return (
      <div className="page">
        <div className="card stack center">
          <Logo size={44} />
          <h2>规则已不存在</h2>
          <button type="button" className="btn btn-primary" onClick={retry} disabled={!target}>
            继续访问
          </button>
        </div>
      </div>
    )
  }

  const waitLeft = confirmAt !== null ? Math.max(0, Math.ceil((confirmAt - now) / 1000)) : 0
  const canEmergency = locked && info.emergencyLeft > 0 && info.strictness !== 'none'

  return (
    <div className="page">
      <div className="card stack">
        <Logo size={44} />
        <div className="stack-sm">
          <span className="badge badge-danger">{info.ruleName}</span>
          <h1>{locked ? '这会儿先不看了' : '本次时间已用完'}</h1>
          {target && <p className="muted">已拦截 {shortUrl(target)}</p>}
        </div>

        {locked && lockedUntil !== undefined ? (
          <div className="stack-sm center">
            <div className="big-time">{formatCountdown(lockedUntil - now)}</div>
            <p className="muted small">{formatClock(lockedUntil)} 解除锁定</p>
          </div>
        ) : (
          <div className="banner banner-ok">锁定已结束。想继续看,请重新设定时间或目标。</div>
        )}

        {info.last && (
          <div className="banner">
            上一次:{info.last.mode === 'goal' ? `目标「${info.last.goalText ?? ''}」` : '时间控制'} ·{' '}
            {STATUS_LABEL[info.last.status]}
          </div>
        )}

        {error && <div className="banner banner-danger">{error}</div>}

        <div className="stack-sm">
          {!locked && (
            <button type="button" className="btn btn-primary btn-block" onClick={retry} disabled={!target}>
              重新设定
            </button>
          )}
          <button type="button" className={`btn btn-block ${locked ? 'btn-primary' : 'btn-ghost'}`} onClick={closeTab}>
            关闭此页
          </button>
        </div>

        {canEmergency && (
          <>
            <hr />
            {confirmAt === null ? (
              <div className="stack-sm">
                <button
                  type="button"
                  className="btn btn-ghost btn-block"
                  onClick={() => (info.strictness === 'friction' ? setConfirmAt(Date.now() + FRICTION_SECONDS * 1000) : unlock())}
                >
                  我有急事,紧急解锁 5 分钟
                </button>
                <p className="small muted center">今天还能用 {info.emergencyLeft} 次</p>
              </div>
            ) : (
              <div className="stack-sm">
                <p className="small muted">真的有必要吗?深呼吸,等 {FRICTION_SECONDS} 秒再决定。</p>
                <div className="row">
                  <button type="button" className="btn grow" onClick={() => setConfirmAt(null)}>
                    算了
                  </button>
                  <button type="button" className="btn btn-danger grow" disabled={waitLeft > 0} onClick={unlock}>
                    {waitLeft > 0 ? `确认解锁(${waitLeft})` : '确认解锁'}
                  </button>
                </div>
              </div>
            )}
          </>
        )}
        {locked && info.strictness === 'none' && (
          <p className="small muted center">这条规则设置为不可绕过。</p>
        )}
      </div>
    </div>
  )
}
