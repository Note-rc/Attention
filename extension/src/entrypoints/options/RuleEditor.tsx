import { useMemo, useState } from 'react'
import { CHECKIN_OPTIONS_MIN } from '@/core/constants'
import { planRuleEdit, effectiveView } from '@/core/ruleChange'
import type { GuardRule, GuardTarget, RuleMode, Strictness } from '@/core/types'
import { findTargetOwner, normalizeWebInput, targetKey, type NormalizeFailReason } from '@/core/webTarget'
import { send } from '@/engine/messages'
import type { AppState } from '@/engine/types'
import { MODE_LABEL, STRICTNESS_HINT, STRICTNESS_LABEL, describePatch } from '@/ui/describe'
import { errorText } from '@/ui/errors'
import { formatMinutes, formatSeconds } from '@/ui/format'
import { requestHostAccess } from '@/ui/permissions'
import { PRESETS } from '@/ui/presets'

const DURATION_POOL = [1, 5, 10, 15, 20, 30, 45, 60, 90, 120]
const LOCKOUT_POOL = [0, 5, 10, 15, 30, 60, 120, 240]
const GRACE_POOL = [0, 15, 30, 60, 120, 300, 600, 1800]

const NORMALIZE_ERROR: Record<NormalizeFailReason, string> = {
  empty: '请输入网址',
  invalid: '网址格式不对',
  unsupported_scheme: '只支持 http 和 https 网站',
  ip_not_supported: '暂不支持 IP 地址',
  invalid_host: '域名不合法,需要形如 example.com',
}

const union = (pool: number[], extra: number[]) => [...new Set([...pool, ...extra])].sort((a, b) => a - b)

/**
 * initial: 要编辑的规则(新建时是带默认值的新规则)
 * isNew: 是否新建
 * preAdded: 打开时预先加入到规则里的网站(从弹窗“加入已有规则”跳转过来时用),保存后才生效
 * state: 当前全部状态
 * onClose: 关闭编辑器
 * onSaved: 保存成功后的提示回调
 */
interface Props {
  initial: GuardRule
  isNew: boolean
  preAdded?: GuardTarget
  state: AppState
  onClose: () => void
  onSaved: (message: string) => void
}

export default function RuleEditor({ initial, isNew, preAdded, state, onClose, onSaved }: Props) {
  const [draft, setDraft] = useState<GuardRule>(() => {
    const { pendingChange: _pending, ...base } = effectiveView(initial)
    // 预加入的网站要在叠加待生效补丁之后再追加,否则补丁里的目标列表会把它覆盖掉
    const targets =
      preAdded && !base.targets.some((t) => targetKey(t) === targetKey(preAdded))
        ? [...base.targets, preAdded]
        : base.targets
    return { ...base, targets, deleted: false }
  })
  const [site, setSite] = useState('')
  const [siteError, setSiteError] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  const set = <K extends keyof GuardRule>(key: K, value: GuardRule[K]) => setDraft((d) => ({ ...d, [key]: value }))

  const cooldownMin = state.settings.cooldownMin
  const current = isNew ? null : (state.rules.find((r) => r.id === initial.id) ?? null)

  // 预览这次修改里哪些会延后生效
  const delayed = useMemo(() => {
    if (!current) return []
    const planned = planRuleEdit(current, { ...draft }, Date.now(), { deviceId: state.deviceId, cooldownMin })
    return planned.pendingChange ? describePatch(planned.pendingChange.patch) : []
  }, [current, draft, state.deviceId, cooldownMin])

  const owns = (target: Pick<GuardTarget, 'kind' | 'value' | 'pathPrefix'>) =>
    findTargetOwner(state.rules, target, draft.id)

  const addTarget = (value: string, pathPrefix?: string): string | null => {
    const key = `${value}|${pathPrefix ?? ''}`
    if (draft.targets.some((t) => `${t.value}|${t.pathPrefix ?? ''}` === key)) return '已经添加过了'
    const owner = owns({ kind: 'web', value, pathPrefix })
    if (owner) return `已经在规则「${owner.name}」里了`
    const target: GuardTarget = {
      kind: 'web',
      value,
      pathPrefix,
      label: pathPrefix ? `${value}${pathPrefix}` : value,
      addedAt: Date.now(),
    }
    setDraft((d) => ({ ...d, targets: [...d.targets, target] }))
    return null
  }

  const submitSite = () => {
    const r = normalizeWebInput(site)
    if (!r.ok) return setSiteError(NORMALIZE_ERROR[r.reason])
    const err = addTarget(r.host, r.pathPrefix)
    setSiteError(err ?? '')
    if (!err) setSite('')
  }

  const addPreset = (hosts: string[], name: string) => {
    const errors: string[] = []
    for (const h of hosts) {
      const err = addTarget(h)
      if (err) errors.push(`${h}:${err}`)
    }
    setSiteError(errors.join(';'))
    if (!isNew || draft.name !== '新规则') return
    setDraft((d) => (d.name === '新规则' ? { ...d, name } : d))
  }

  const removeTarget = (t: GuardTarget) =>
    setDraft((d) => ({ ...d, targets: d.targets.filter((x) => !(x.value === t.value && x.pathPrefix === t.pathPrefix)) }))

  const toggleDuration = (m: number) => {
    const has = draft.durationOptionsMin.includes(m)
    const next = has ? draft.durationOptionsMin.filter((x) => x !== m) : [...draft.durationOptionsMin, m]
    if (next.length === 0) return
    const sorted = next.sort((a, b) => a - b)
    setDraft((d) => ({
      ...d,
      durationOptionsMin: sorted,
      defaultDurationMin: sorted.includes(d.defaultDurationMin) ? d.defaultDurationMin : sorted[sorted.length - 1],
    }))
  }

  const webHosts = [...new Set(draft.targets.filter((t) => t.kind === 'web').map((t) => t.value))]

  const save = async () => {
    if (busy) return
    if (webHosts.length === 0) return setError('至少添加一个网站')
    setBusy(true)
    setError('')
    // 必须是点击手势里的第一个异步调用,否则浏览器不会弹出授权框
    const granted = await requestHostAccess(webHosts)
    if (!granted) {
      setBusy(false)
      return setError('需要允许访问这些网站的数据,才能在打开它们时拦截。')
    }
    const res = await send({ type: 'rule:save', draft })
    setBusy(false)
    if (!res.ok) return setError(errorText(res))
    const pending = res.rule.pendingChange
    onSaved(pending ? `已保存,部分改动将在 ${formatMinutes(cooldownMin)} 后生效` : '已保存')
    onClose()
  }

  const presetsLeft = PRESETS.filter((p) => p.hosts.some((h) => !draft.targets.some((t) => t.value === h) && !owns({ kind: 'web', value: h })))

  return (
    <div className="backdrop" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal" role="dialog" aria-label={isNew ? '添加规则' : '编辑规则'}>
        <h2>{isNew ? '添加规则' : '编辑规则'}</h2>

        {preAdded && draft.targets.some((t) => targetKey(t) === targetKey(preAdded)) && (
          <div className="banner">
            已把 <b>{preAdded.label ?? preAdded.value}</b> 加入这条规则,点“保存”后生效。加入网站属于收紧改动,不需要冷静期。
          </div>
        )}

        <label className="field">
          规则名称
          <input type="text" value={draft.name} maxLength={30} onChange={(e) => set('name', e.target.value)} placeholder="例如:短视频" />
        </label>

        <div className="stack-sm">
          <span className="section-title">要守门的网站</span>
          <div className="chips">
            {draft.targets.length === 0 && <span className="muted">还没有添加网站</span>}
            {draft.targets.map((t) => (
              <span className="target" key={`${t.value}|${t.pathPrefix ?? ''}`}>
                {t.label ?? t.value}
                <button type="button" aria-label={`移除 ${t.value}`} onClick={() => removeTarget(t)}>
                  ×
                </button>
              </span>
            ))}
          </div>
          <div className="row">
            <input
              type="text"
              value={site}
              placeholder="输入网址,如 youtube.com 或 youtube.com/shorts"
              onChange={(e) => {
                setSite(e.target.value)
                setSiteError('')
              }}
              onKeyDown={(e) => e.key === 'Enter' && submitSite()}
            />
            <button type="button" className="btn" aria-label="添加网站" onClick={submitSite}>
              添加
            </button>
          </div>
          {siteError && <span className="small" style={{ color: 'var(--danger)' }}>{siteError}</span>}
          <span className="small muted">默认连同子域名一起拦截。写上路径(如 /shorts)则只拦截该路径下的页面。</span>
          {presetsLeft.length > 0 && (
            <div className="chips">
              {presetsLeft.map((p) => (
                <button type="button" className="chip" key={p.name} aria-pressed={false} onClick={() => addPreset(p.hosts, p.name)}>
                  + {p.name}
                </button>
              ))}
            </div>
          )}
          {!isNew && <span className="small muted">删除网站属于放宽改动,需要等冷静期后才生效。</span>}
        </div>

        <div className="stack-sm">
          <span className="section-title">守门方式</span>
          <div className="seg">
            {(['time', 'goal', 'ask'] as RuleMode[]).map((m) => (
              <button type="button" key={m} aria-pressed={draft.mode === m} onClick={() => set('mode', m)}>
                {MODE_LABEL[m]}
              </button>
            ))}
          </div>
          <span className="small muted">
            {draft.mode === 'time' && '打开时选一个时长,时间一到就拦截。'}
            {draft.mode === 'goal' && '打开时写下本次目标,之后定时问你完成了没有。'}
            {draft.mode === 'ask' && '每次打开时让你自己选:限时,或者写目标。'}
          </span>
        </div>

        {draft.mode !== 'goal' && (
          <div className="stack">
            <div className="stack-sm">
              <span className="section-title">可选时长(最大值就是单次上限)</span>
              <div className="chips">
                {union(DURATION_POOL, draft.durationOptionsMin).map((m) => (
                  <button type="button" className="chip" key={m} aria-pressed={draft.durationOptionsMin.includes(m)} onClick={() => toggleDuration(m)}>
                    {formatMinutes(m)}
                  </button>
                ))}
              </div>
            </div>
            <div className="row wrap">
              <label className="field grow">
                默认选中
                <select value={draft.defaultDurationMin} onChange={(e) => set('defaultDurationMin', Number(e.target.value))}>
                  {draft.durationOptionsMin.map((m) => (
                    <option key={m} value={m}>
                      {formatMinutes(m)}
                    </option>
                  ))}
                </select>
              </label>
              <label className="field grow">
                超时后锁定
                <select value={draft.lockoutMin} onChange={(e) => set('lockoutMin', Number(e.target.value))}>
                  {union(LOCKOUT_POOL, [draft.lockoutMin]).map((m) => (
                    <option key={m} value={m}>
                      {m === 0 ? '不锁定,只拦截当次' : formatMinutes(m)}
                    </option>
                  ))}
                </select>
              </label>
            </div>
          </div>
        )}

        {draft.mode !== 'time' && (
          <div className="stack">
            <div className="stack-sm">
              <span className="section-title">询问间隔上限(打开时只能选不超过它的档位)</span>
              <div className="chips">
                {union(CHECKIN_OPTIONS_MIN, [draft.checkInIntervalMin]).map((m) => (
                  <button type="button" className="chip" key={m} aria-pressed={draft.checkInIntervalMin === m} onClick={() => set('checkInIntervalMin', m)}>
                    {formatMinutes(m)}
                  </button>
                ))}
              </div>
            </div>
            <label className="field">
              连续回答“还没”几次后升级提醒
              <select value={draft.maxNotDoneCount} onChange={(e) => set('maxNotDoneCount', Number(e.target.value))}>
                {union([1, 2, 3, 4, 5, 6, 8, 10], [draft.maxNotDoneCount]).map((n) => (
                  <option key={n} value={n}>
                    {n} 次
                  </option>
                ))}
              </select>
              <span className="hint">升级后会建议你离开,并把询问间隔减半。</span>
            </label>
          </div>
        )}

        <div className="row wrap">
          <label className="field grow">
            关掉页面后会话保留
            <select value={draft.graceLeaveSec} onChange={(e) => set('graceLeaveSec', Number(e.target.value))}>
              {union(GRACE_POOL, [draft.graceLeaveSec]).map((s) => (
                <option key={s} value={s}>
                  {s === 0 ? '立即结束' : formatSeconds(s)}
                </option>
              ))}
            </select>
            <span className="hint">只算实际使用的时间:离开期间计时暂停,重新打开接着算。超过这个时间没回来,会话就结束。</span>
          </label>
        </div>

        <div className="stack-sm">
          <span className="section-title">锁定期内能不能绕过</span>
          <div className="seg">
            {(['none', 'friction', 'relaxed'] as Strictness[]).map((s) => (
              <button type="button" key={s} aria-pressed={draft.strictness === s} onClick={() => set('strictness', s)}>
                {STRICTNESS_LABEL[s]}
              </button>
            ))}
          </div>
          <span className="small muted">{STRICTNESS_HINT[draft.strictness]}</span>
        </div>

        {!isNew && delayed.length > 0 && (
          <div className="banner banner-warn stack-sm">
            <b>以下改动会在 {formatMinutes(cooldownMin)} 后才生效(放宽限制需要冷静期):</b>
            <ul style={{ margin: 0, paddingLeft: 18 }}>
              {delayed.map((d) => (
                <li key={d}>{d}</li>
              ))}
            </ul>
          </div>
        )}
        {error && <div className="banner banner-danger">{error}</div>}

        <div className="row modal-actions">
          <button type="button" className="btn" onClick={onClose}>
            取消
          </button>
          <button type="button" className="btn btn-primary" disabled={busy} onClick={save}>
            保存
          </button>
        </div>
      </div>
    </div>
  )
}