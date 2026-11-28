import { effectiveView } from '@/core/ruleChange'
import type { GuardRule } from '@/core/types'
import { send } from '@/engine/messages'
import type { AppState } from '@/engine/types'
import { MODE_LABEL, describePatch, ruleSummary } from '@/ui/describe'
import { errorText } from '@/ui/errors'
import { formatCountdown } from '@/ui/format'
import { useNow } from '@/ui/hooks'
import { requestHostAccess, useMissingHosts } from '@/ui/permissions'

/**
 * state: 当前全部状态
 * onEdit: 打开编辑器
 * onNew: 新建规则
 * notify: 弹出提示
 */
interface Props {
  state: AppState
  onEdit: (rule: GuardRule) => void
  onNew: () => void
  notify: (message: string) => void
}

/** 去掉待生效补丁的规则副本,用于撤销和切换开关 */
function base(rule: GuardRule): GuardRule {
  const { pendingChange: _pending, ...rest } = rule
  return rest
}

const hostsOf = (rule: GuardRule): string[] => [
  ...new Set(rule.targets.filter((t) => t.kind === 'web').map((t) => t.value)),
]

export default function RulesPanel({ state, onEdit, onNew, notify }: Props) {
  const now = useNow(1000)
  const rules = state.rules.filter((r) => !r.deleted)
  // 导入数据、或在浏览器里撤销了权限后,规则还在但拦截不会生效,需要提醒重新授权
  const missing = useMissingHosts(rules.filter((r) => r.enabled).flatMap(hostsOf))
  const grantMissing = async () => {
    notify((await requestHostAccess(missing)) ? '已授权' : '没有授权,这些网站不会被拦截')
  }

  const save = async (draft: GuardRule, okMessage: string) => {
    const res = await send({ type: 'rule:save', draft })
    notify(res.ok ? (res.rule.pendingChange ? '已记录,冷静期后生效' : okMessage) : errorText(res))
  }

  // 开关用的是当前生效的值再叠加待生效补丁,这样不会误改其他待生效的字段
  const toggleEnabled = async (rule: GuardRule) => {
    const view = effectiveView(rule)
    // 重新启用时需要主机权限,这一步必须是点击手势里的第一个异步调用
    if (!view.enabled && !(await requestHostAccess(hostsOf(view)))) return notify('需要允许访问这些网站的数据,才能启用拦截')
    await save({ ...base(view), enabled: !view.enabled }, view.enabled ? '已停用' : '已启用')
  }

  const remove = (rule: GuardRule) => {
    if (!confirm(`确定删除规则「${rule.name}」?删除属于放宽改动,冷静期后才会生效。`)) return
    save({ ...base(effectiveView(rule)), deleted: true }, '已删除')
  }

  const cancelPending = (rule: GuardRule) => save(base(rule), '已撤销待生效的改动')

  if (rules.length === 0) {
    return (
      <div className="panel stack center">
        <h2>还没有守门规则</h2>
        <p className="muted">添加一个你想控制的网站,打开它时就会先停一下。</p>
        <div>
          <button type="button" className="btn btn-primary" onClick={onNew}>
            添加第一条规则
          </button>
        </div>
      </div>
    )
  }

  return (
    <div className="stack">
      {missing.length > 0 && (
        <div className="banner banner-warn row-between">
          <span>
            还没有授权访问 <b>{missing.join('、')}</b>,这些网站现在不会被拦截。
          </span>
          <button type="button" className="btn btn-sm btn-primary" onClick={grantMissing}>
            授权
          </button>
        </div>
      )}
      <div className="row-between">
        <span className="muted">共 {rules.length} 条规则</span>
        <button type="button" className="btn btn-primary" onClick={onNew}>
          添加规则
        </button>
      </div>

      {rules.map((rule) => {
        const pending = rule.pendingChange
        const runtime = state.runtime[rule.id]
        const live = runtime?.session?.status === 'active'
        const lockedUntil = runtime?.lockedUntil !== undefined && runtime.lockedUntil > now ? runtime.lockedUntil : undefined
        const view = effectiveView(rule)
        return (
          <div key={rule.id} className={`panel rule-card ${rule.enabled ? '' : 'disabled'}`}>
            <div className="row-between">
              <div className="row wrap">
                <span className="rule-title">{rule.name}</span>
                <span className="badge badge-primary">{MODE_LABEL[rule.mode]}</span>
                {live && <span className="badge badge-ok">会话进行中</span>}
                {lockedUntil !== undefined && <span className="badge badge-danger">锁定 {formatCountdown(lockedUntil - now)}</span>}
                {!rule.enabled && <span className="badge">已停用</span>}
              </div>
              <label className="switch" title={rule.enabled ? '停用' : '启用'}>
                <input type="checkbox" checked={view.enabled} onChange={() => toggleEnabled(rule)} aria-label={`启用 ${rule.name}`} />
                <span />
              </label>
            </div>

            <div className="chips">
              {rule.targets.map((t) => (
                <span className="badge" key={`${t.value}|${t.pathPrefix ?? ''}`}>
                  {t.label ?? t.value}
                </span>
              ))}
            </div>
            <span className="small muted">{ruleSummary(rule)}</span>

            {pending && (
              <div className="banner banner-warn stack-sm">
                <div className="row-between">
                  <b>冷静期剩余 {formatCountdown(pending.effectiveAt - now)},到点后生效</b>
                  <button type="button" className="btn btn-sm" onClick={() => cancelPending(rule)}>
                    撤销改动
                  </button>
                </div>
                <ul style={{ margin: 0, paddingLeft: 18 }}>
                  {describePatch(pending.patch).map((d) => (
                    <li key={d}>{d}</li>
                  ))}
                </ul>
              </div>
            )}

            <div className="row">
              <button type="button" className="btn btn-sm" onClick={() => onEdit(rule)}>
                编辑
              </button>
              <button type="button" className="btn btn-sm btn-ghost" onClick={() => remove(rule)}>
                删除
              </button>
            </div>
          </div>
        )
      })}
    </div>
  )
}
