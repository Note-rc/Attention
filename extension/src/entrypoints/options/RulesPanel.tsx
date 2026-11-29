import type { GuardRule } from '@/core/types'
import { send } from '@/engine/messages'
import type { AppState } from '@/engine/types'
import { t } from '@/i18n'
import { modeLabel, ruleSummary } from '@/ui/describe'
import { errorText } from '@/ui/errors'
import { formatCountdown } from '@/ui/format'
import { useNow } from '@/ui/hooks'
import { requestHostAccess, useMissingHosts } from '@/ui/permissions'
import T from '@/ui/T'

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

const hostsOf = (rule: GuardRule): string[] => [
  ...new Set(rule.targets.filter((tg) => tg.kind === 'web').map((tg) => tg.value)),
]

export default function RulesPanel({ state, onEdit, onNew, notify }: Props) {
  const now = useNow(1000)
  const rules = state.rules.filter((r) => !r.deleted)
  // 导入数据、或在浏览器里撤销了权限后,规则还在但拦截不会生效,需要提醒重新授权
  const missing = useMissingHosts(rules.filter((r) => r.enabled).flatMap(hostsOf))
  const grantMissing = async () => {
    notify(t((await requestHostAccess(missing)) ? 'rules.granted' : 'rules.notGranted'))
  }

  const save = async (draft: GuardRule, okMessage: string) => {
    const res = await send({ type: 'rule:save', draft })
    notify(res.ok ? okMessage : errorText(res))
  }

  const toggleEnabled = async (rule: GuardRule) => {
    // 重新启用时需要主机权限,这一步必须是点击手势里的第一个异步调用
    if (!rule.enabled && !(await requestHostAccess(hostsOf(rule)))) return notify(t('rules.needAccessEnable'))
    await save({ ...rule, enabled: !rule.enabled }, t(rule.enabled ? 'rules.disabledMsg' : 'rules.enabledMsg'))
  }

  const remove = (rule: GuardRule) => {
    if (!confirm(t('rules.confirmDelete', { name: rule.name }))) return
    save({ ...rule, deleted: true }, t('rules.deleted'))
  }

  if (rules.length === 0) {
    return (
      <div className="panel stack center">
        <h2>{t('rules.emptyTitle')}</h2>
        <p className="muted">{t('rules.emptyBody')}</p>
        <div>
          <button type="button" className="btn btn-primary" onClick={onNew}>
            {t('rules.addFirst')}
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
            <T k="rules.missingAccess" p={{ hosts: missing.join(t('common.listSep')) }} />
          </span>
          <button type="button" className="btn btn-sm btn-primary" onClick={grantMissing}>
            {t('rules.grant')}
          </button>
        </div>
      )}
      <div className="row-between">
        <span className="muted">{t('rules.count', { n: rules.length })}</span>
        <button type="button" className="btn btn-primary" onClick={onNew}>
          {t('rules.add')}
        </button>
      </div>

      {rules.map((rule) => {
        const runtime = state.runtime[rule.id]
        const live = runtime?.session?.status === 'active'
        const lockedUntil = runtime?.lockedUntil !== undefined && runtime.lockedUntil > now ? runtime.lockedUntil : undefined
        return (
          <div key={rule.id} className={`panel rule-card ${rule.enabled ? '' : 'disabled'}`}>
            <div className="row-between">
              <div className="row wrap">
                <span className="rule-title">{rule.name}</span>
                <span className="badge badge-primary">{modeLabel(rule.mode)}</span>
                {live && <span className="badge badge-ok">{t('rules.live')}</span>}
                {lockedUntil !== undefined && <span className="badge badge-danger">{t('rules.lockedBadge', { t: formatCountdown(lockedUntil - now) })}</span>}
                {!rule.enabled && <span className="badge">{t('rules.disabledBadge')}</span>}
              </div>
              <label className="switch" title={t(rule.enabled ? 'rules.toggleDisable' : 'rules.toggleEnable')}>
                <input type="checkbox" checked={rule.enabled} onChange={() => toggleEnabled(rule)} aria-label={t('rules.ariaEnable', { name: rule.name })} />
                <span />
              </label>
            </div>

            <div className="chips">
              {rule.targets
                .filter((tg) => tg.kind === 'web')
                .map((tg) => (
                  <span className="badge" key={`${tg.value}|${tg.pathPrefix ?? ''}`}>
                    {tg.label ?? tg.value}
                  </span>
                ))}
            </div>
            <span className="small muted">{ruleSummary(rule)}</span>

            <div className="row">
              <button type="button" className="btn btn-sm" onClick={() => onEdit(rule)}>
                {t('common.edit')}
              </button>
              <button type="button" className="btn btn-sm btn-ghost" onClick={() => remove(rule)}>
                {t('common.delete')}
              </button>
            </div>
          </div>
        )
      })}
    </div>
  )
}
