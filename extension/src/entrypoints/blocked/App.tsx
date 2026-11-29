import { useCallback, useEffect, useMemo, useState } from 'react'
import { browser } from 'wxt/browser'
import { send, type BlockedInfo } from '@/engine/messages'
import { parsePageParams, safeHttpUrl } from '@/engine/pageUrl'
import { t } from '@/i18n'
import { errorText } from '@/ui/errors'
import { formatClock, formatCountdown, shortUrl, statusLabel } from '@/ui/format'
import { useNow } from '@/ui/hooks'
import Logo from '@/ui/Logo'

/** 冷静后可用(摩擦解锁):点击后必须等这么多秒才能确认 */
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
    const res = await send({ type: 'session:emergencyUnlock', ruleId, url: target ?? undefined })
    if (res.ok) return target ? location.replace(target) : undefined
    setError(errorText(res))
    setConfirmAt(null)
    load()
  }

  if (info === undefined) return <div className="page muted">{t('common.loading')}</div>
  if (info === null) {
    return (
      <div className="page">
        <div className="card stack center">
          <Logo size={44} />
          <h2>{t('blocked.ruleGone')}</h2>
          <button type="button" className="btn btn-primary" onClick={retry} disabled={!target}>
            {t('blocked.continue')}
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
          <span className="badge badge-primary">{info.ruleName}</span>
          <h1>{locked ? t('blocked.titleLocked') : t('blocked.titleExpired')}</h1>
          {target && <p className="muted">{t('blocked.blockedUrl', { url: shortUrl(target) })}</p>}
        </div>

        {locked && lockedUntil !== undefined ? (
          <div className="stack-sm center">
            <div className="big-time">{formatCountdown(lockedUntil - now)}</div>
            <p className="muted small">{t('blocked.unlockAt', { time: formatClock(lockedUntil) })}</p>
          </div>
        ) : (
          <div className="banner banner-ok">{t('blocked.lockEnded')}</div>
        )}

        <p className="muted small center">{t('blocked.nudge')}</p>

        {info.last && (
          <div className="banner">
            {t('blocked.last', {
              what: info.last.mode === 'goal' ? t('blocked.lastGoal', { goal: info.last.goalText ?? '' }) : t('mode.time'),
              status: statusLabel(info.last.status),
            })}
          </div>
        )}

        {error && <div className="banner banner-danger">{error}</div>}

        <div className="stack-sm">
          {!locked && (
            <button type="button" className="btn btn-primary btn-block" onClick={retry} disabled={!target}>
              {t('blocked.reset')}
            </button>
          )}
          <button type="button" className={`btn btn-block ${locked ? 'btn-primary' : 'btn-ghost'}`} onClick={closeTab}>
            {t('blocked.close')}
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
                  {t('blocked.emergency')}
                </button>
                <p className="small muted center">{t('blocked.emergencyLeft', { n: info.emergencyLeft })}</p>
              </div>
            ) : (
              <div className="stack-sm">
                <p className="small muted">{t('blocked.frictionHint', { n: FRICTION_SECONDS })}</p>
                <div className="row">
                  <button type="button" className="btn grow" onClick={() => setConfirmAt(null)}>
                    {t('common.cancel')}
                  </button>
                  <button type="button" className="btn btn-danger grow" disabled={waitLeft > 0} onClick={unlock}>
                    {waitLeft > 0 ? t('blocked.confirmWait', { n: waitLeft }) : t('blocked.confirm')}
                  </button>
                </div>
              </div>
            )}
          </>
        )}
        {locked && info.strictness === 'none' && <p className="small muted center">{t('blocked.noBypass')}</p>}
      </div>
    </div>
  )
}
