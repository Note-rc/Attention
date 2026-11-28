import { useEffect, useState } from 'react'
import { browser } from 'wxt/browser'
import type { GuardRule, Session } from '@/core/types'
import { findTargetOwner, isActiveRule, normalizeWebInput } from '@/core/webTarget'
import { send } from '@/engine/messages'
import { formatClock, formatCountdown, formatMinutes } from '@/ui/format'
import { useAppState, useNow } from '@/ui/hooks'
import Logo from '@/ui/Logo'
import { buildOptionsHash } from '@/ui/optionsHash'

/** “加入守门”下拉框里代表新建规则的选项值 */
const NEW_RULE = ''

/**
 * rule: 所属规则
 * kind: 展示类型(进行中的会话 / 锁定中)
 * session: 进行中的会话,仅 session 类型有
 * until: 锁定截止时间戳,仅 locked 类型有
 */
type Item =
  | { rule: GuardRule; kind: 'session'; session: Session }
  | { rule: GuardRule; kind: 'locked'; until: number }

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

  if (!state) return <div className="popup muted">加载中…</div>

  const rules = state.rules.filter((r) => isActiveRule(r))
  const items = rules.flatMap((rule): Item[] => {
    const rt = state.runtime[rule.id]
    const s = rt?.session
    if (s && s.status === 'active') return [{ rule, kind: 'session', session: s }]
    if (rt?.lockedUntil !== undefined && rt.lockedUntil > now) return [{ rule, kind: 'locked', until: rt.lockedUntil }]
    return []
  })

  const owner = host ? findTargetOwner(state.rules, { kind: 'web', value: host }) : null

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
          <h2>专注守门人</h2>
        </div>
        <button type="button" className="btn btn-sm" onClick={() => openOptions()}>
          管理规则
        </button>
      </div>

      {items.length === 0 && (
        <div className="banner">
          {rules.length === 0 ? '还没有守门规则,先添加一个要控制的网站吧。' : '现在没有进行中的会话。'}
        </div>
      )}

      {items.map((it) => (
        <div className="item" key={it.rule.id}>
          <div className="row-between">
            <b>{it.rule.name}</b>
            {it.kind === 'locked' && <span className="badge badge-danger">锁定中</span>}
            {it.kind === 'session' && it.session.mode === 'time' && <span className="badge badge-primary">时间控制</span>}
            {it.kind === 'session' && it.session.mode === 'goal' && <span className="badge badge-primary">计划目标</span>}
          </div>

          {it.kind === 'locked' && (
            <>
              <div className="time">{formatCountdown(it.until - now)}</div>
              <span className="small muted">{formatClock(it.until)} 解除锁定</span>
            </>
          )}

          {it.kind === 'session' && it.session.mode === 'time' && it.session.deadlineAt !== undefined && (
            <>
              <div className="time">{formatCountdown(it.session.deadlineAt - (it.session.leftAt ?? now))}</div>
              <span className="small muted">
                {it.session.emergency
                  ? '紧急解锁'
                  : it.session.leftAt !== undefined
                    ? '已离开,计时暂停'
                    : `${formatClock(it.session.deadlineAt)} 到期`}
              </span>
            </>
          )}

          {it.kind === 'session' && it.session.mode === 'goal' && (
            <>
              <div className="goal-text">{it.session.goalText}</div>
              <span className="small muted">
                {it.session.awaitingAnswerSince !== undefined
                  ? '正在等你回答"完成了吗?"'
                  : it.session.nextCheckInAt !== undefined
                    ? `下次询问 ${formatClock(it.session.nextCheckInAt)} · 每 ${formatMinutes(it.session.checkInIntervalMin ?? 0)}`
                    : ''}
              </span>
              <div className="row">
                <button
                  type="button"
                  className="btn btn-sm btn-primary"
                  onClick={() => send({ type: 'session:finish', ruleId: it.rule.id, answer: 'done' })}
                >
                  已完成
                </button>
                <button
                  type="button"
                  className="btn btn-sm"
                  onClick={() => send({ type: 'session:finish', ruleId: it.rule.id, answer: 'giveUp' })}
                >
                  放弃
                </button>
              </div>
            </>
          )}
        </div>
      ))}

      {host && (
        <div className="item">
          {owner ? (
            <span className="small muted">
              <b>{host}</b> 已在规则「{owner.name}」里
            </span>
          ) : (
            <>
              <span className="small">
                当前网站 <b>{host}</b>
              </span>
              <div className="row">
                {joinable.length > 0 && (
                  <select
                    className="grow join-select"
                    aria-label="加入到"
                    value={joinRule?.id ?? NEW_RULE}
                    onChange={(e) => setJoinTarget(e.target.value)}
                  >
                    <option value={NEW_RULE}>新建规则</option>
                    <optgroup label="加入已有规则">
                      {joinable.map((r) => (
                        <option key={r.id} value={r.id}>
                          {r.enabled ? r.name : `${r.name}(已停用)`}
                        </option>
                      ))}
                    </optgroup>
                  </select>
                )}
                <button type="button" className="btn btn-sm" onClick={join}>
                  加入守门
                </button>
              </div>
            </>
          )}
        </div>
      )}
    </div>
  )
}
