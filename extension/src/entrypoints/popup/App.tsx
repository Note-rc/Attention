import { useEffect, useState } from 'react'
import { browser } from 'wxt/browser'
import type { GuardRule, Session } from '@/core/types'
import { findTargetOwner, isActiveRule, normalizeWebInput } from '@/core/webTarget'
import { send } from '@/engine/messages'
import { t } from '@/i18n'
import { formatClock, formatMinutes } from '@/ui/format'
import { useAppState, useNow } from '@/ui/hooks'
import Logo from '@/ui/Logo'
import { buildOptionsHash } from '@/ui/optionsHash'
import { totalsOf, withinDays } from '@/ui/stats'
import T from '@/ui/T'

/** “加入守门”下拉框里代表新建规则的选项值 */
const NEW_RULE = ''

/**
 * rule: 所属规则
 * session: 进行中的会话
 */
interface Item {
  rule: GuardRule
  session: Session
}

/** 当前标签页的网站;无法读取或不是网页时为空 */
function useCurrentHost(): string | null {
  const [host, setHost] = useState<string | null>(null)
  useEffect(() => {
    browser.tabs.query({ active: true, currentWindow: true }).then(([tab]) => {
      if (!tab?.url || !/^https?:/i.test(tab.url)) return
      const r = normalizeWebInput(tab.url)
      if (r.ok) setHost(r.host)
    })
  }, [])
  return host
}

const openOptions = (hash = '') => {
  browser.tabs.create({ url: browser.runtime.getURL(`/options.html${hash}` as '/options.html') })
  window.close()
}

export default function App() {
  const state = useAppState()
  const now = useNow(1000)
  const host = useCurrentHost()
  const [joinTarget, setJoinTarget] = useState(NEW_RULE)

  if (!state) return <div className="popup muted">{t('common.loading')}</div>

  const rules = state.rules.filter((r) => isActiveRule(r))
  const items = rules.flatMap((rule): Item[] => {
    const rt = state.runtime[rule.id]
    const s = rt?.session
    return s && s.status === 'active' ? [{ rule, session: s }] : []
  })

  const owner = host ? findTargetOwner(state.rules, { kind: 'web', value: host }) : null

  // 今天已经投入了多少:已结束的会话加上各规则进行中的,按本地日统计
  const activeSessions = items.map((it) => it.session)
  const todayTotals = totalsOf(
    withinDays([...state.sessions, ...activeSessions], now, -new Date().getTimezoneOffset(), 1),
    now,
  )

  // 可以加入的已有规则:没删除的都行(停用的规则也可以先加进去)
  const joinable = state.rules.filter((r) => !r.deleted)
  // 选中的规则可能在别处被删掉了,这时退回新建
  const joinRule = joinable.find((r) => r.id === joinTarget)
  const join = () => {
    if (!host) return
    openOptions(buildOptionsHash(joinRule ? { kind: 'add', host, ruleId: joinRule.id } : { kind: 'new', host }))
  }

  return (
    <div className="popup">
      <div className="row-between">
        <div className="row">
          <Logo size={28} />
          <h2>{t('app.name')}</h2>
        </div>
        <button type="button" className="btn btn-sm" onClick={() => openOptions()}>
          {t('popup.manage')}
        </button>
      </div>

      {todayTotals.count > 0 && (
        <span className="small muted">
          {t('popup.today', {
            count: todayTotals.count,
            time: todayTotals.minutes === 0 ? t('fmt.underMinute') : formatMinutes(todayTotals.minutes),
          })}
        </span>
      )}

      {items.length === 0 && (
        <div className="banner">{rules.length === 0 ? t('popup.noRules') : t('popup.noSession')}</div>
      )}

      {items.map((it) => (
        <div className="item" key={it.rule.id}>
          <b>{it.rule.name}</b>

          {(it.session.targetLabel ?? it.session.targetValue) && (
            <span className="small muted">{it.session.targetLabel ?? it.session.targetValue}</span>
          )}

          <div className="goal-text">{it.session.goalText}</div>
          <span className="small muted">
            {it.session.awaitingAnswerSince !== undefined
              ? t('popup.awaiting')
              : it.session.leftAt !== undefined
                ? t('popup.paused')
                : t('popup.nextCheck', {
                    time: formatClock(it.session.nextCheckInAt),
                    every: formatMinutes(it.session.checkInIntervalMin),
                  })}
          </span>
          <div className="row">
            <button
              type="button"
              className="btn btn-sm btn-primary"
              onClick={() => send({ type: 'session:finish', ruleId: it.rule.id, answer: 'done' })}
            >
              {t('common.done')}
            </button>
            <button
              type="button"
              className="btn btn-sm"
              onClick={() => send({ type: 'session:finish', ruleId: it.rule.id, answer: 'giveUp' })}
            >
              {t('common.giveUp')}
            </button>
          </div>
        </div>
      ))}

      {host && (
        <div className="item">
          {owner ? (
            <span className="small muted">
              <T k="popup.alreadyIn" p={{ host, rule: owner.name }} />
            </span>
          ) : (
            <>
              <span className="small">
                <T k="popup.currentSite" p={{ host }} />
              </span>
              <div className="row">
                {joinable.length > 0 && (
                  <select
                    className="grow join-select"
                    aria-label={t('popup.joinTo')}
                    value={joinRule?.id ?? NEW_RULE}
                    onChange={(e) => setJoinTarget(e.target.value)}
                  >
                    <option value={NEW_RULE}>{t('popup.newRule')}</option>
                    <optgroup label={t('popup.joinExisting')}>
                      {joinable.map((r) => (
                        <option key={r.id} value={r.id}>
                          {r.enabled ? r.name : t('popup.disabledSuffix', { name: r.name })}
                        </option>
                      ))}
                    </optgroup>
                  </select>
                )}
                <button type="button" className="btn btn-sm" onClick={join}>
                  {t('popup.addGuard')}
                </button>
              </div>
            </>
          )}
        </div>
      )}
    </div>
  )
}
