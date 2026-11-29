import { useState } from 'react'
import { CHECKIN_OPTIONS_MIN } from '@/core/constants'
import type { GuardRule, GuardTarget, RuleMode, Strictness } from '@/core/types'
import { findTargetOwner, normalizeWebInput, targetKey } from '@/core/webTarget'
import { send } from '@/engine/messages'
import type { AppState } from '@/engine/types'
import { t } from '@/i18n'
import { modeLabel, strictnessHint, strictnessLabel } from '@/ui/describe'
import { errorText } from '@/ui/errors'
import { formatMinutes, formatSeconds } from '@/ui/format'
import { requestHostAccess } from '@/ui/permissions'
import { PRESETS } from '@/ui/presets'
import T from '@/ui/T'

const DURATION_POOL = [1, 5, 10, 15, 20, 30, 45, 60, 90, 120]
const LOCKOUT_POOL = [0, 5, 10, 15, 30, 60, 120, 240]
const GRACE_POOL = [0, 15, 30, 60, 120, 300, 600, 1800]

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
    const targets =
      preAdded && !initial.targets.some((tg) => targetKey(tg) === targetKey(preAdded))
        ? [...initial.targets, preAdded]
        : initial.targets
    return { ...initial, targets, deleted: false }
  })
  const [site, setSite] = useState('')
  const [siteError, setSiteError] = useState('')
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)

  const set = <K extends keyof GuardRule>(key: K, value: GuardRule[K]) => setDraft((d) => ({ ...d, [key]: value }))

  const owns = (target: Pick<GuardTarget, 'kind' | 'value' | 'pathPrefix'>) =>
    findTargetOwner(state.rules, target, draft.id)

  const webTargets = draft.targets.filter((tg) => tg.kind === 'web')

  const addTarget = (value: string, pathPrefix?: string): string | null => {
    const key = `${value}|${pathPrefix ?? ''}`
    if (webTargets.some((tg) => `${tg.value}|${tg.pathPrefix ?? ''}` === key)) return t('editor.alreadyAdded')
    const owner = owns({ kind: 'web', value, pathPrefix })
    if (owner) return t('editor.ownedBy', { rule: owner.name })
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
    if (!r.ok) return setSiteError(t(`norm.${r.reason}`))
    const err = addTarget(r.host, r.pathPrefix)
    setSiteError(err ?? '')
    if (!err) setSite('')
  }

  const addPreset = (hosts: string[], name: string) => {
    const errors: string[] = []
    for (const h of hosts) {
      const err = addTarget(h)
      if (err) errors.push(`${h}: ${err}`)
    }
    setSiteError(errors.join('; '))
    // 规则名还是默认名时,顺手改成预设的名字
    const defaultName = t('options.defaultRuleName')
    if (!isNew || draft.name !== defaultName) return
    setDraft((d) => (d.name === defaultName ? { ...d, name } : d))
  }

  const removeTarget = (target: GuardTarget) =>
    setDraft((d) => ({
      ...d,
      targets: d.targets.filter((x) => !(x.kind === target.kind && x.value === target.value && x.pathPrefix === target.pathPrefix)),
    }))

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

  const webHosts = [...new Set(draft.targets.filter((tg) => tg.kind === 'web').map((tg) => tg.value))]

  const save = async () => {
    if (busy) return
    if (webHosts.length === 0) return setError(t('editor.atLeastOne'))
    setBusy(true)
    setError('')
    // 必须是点击手势里的第一个异步调用,否则浏览器不会弹出授权框
    const granted = await requestHostAccess(webHosts)
    if (!granted) {
      setBusy(false)
      return setError(t('editor.needAccess'))
    }
    const res = await send({ type: 'rule:save', draft })
    setBusy(false)
    if (!res.ok) return setError(errorText(res))
    onSaved(t('common.saved'))
    onClose()
  }

  const presetsLeft = PRESETS.filter((p) =>
    p.hosts.some((h) => !webTargets.some((tg) => tg.value === h) && !owns({ kind: 'web', value: h })),
  )

  const title = t(isNew ? 'editor.titleAdd' : 'editor.titleEdit')

  return (
    <div className="backdrop" onMouseDown={(e) => e.target === e.currentTarget && onClose()}>
      <div className="modal" role="dialog" aria-label={title}>
        <h2>{title}</h2>

        {preAdded && draft.targets.some((tg) => targetKey(tg) === targetKey(preAdded)) && (
          <div className="banner">
            <T k="editor.preAdded" p={{ label: preAdded.label ?? preAdded.value }} />
          </div>
        )}

        <label className="field">
          {t('editor.name')}
          <input
            type="text"
            value={draft.name}
            maxLength={30}
            onChange={(e) => set('name', e.target.value)}
            placeholder={t('editor.namePlaceholder')}
          />
        </label>

        <div className="stack-sm">
          <span className="section-title">{t('editor.sites')}</span>
          <div className="chips">
            {webTargets.length === 0 && <span className="muted">{t('editor.noSites')}</span>}
            {webTargets.map((tg) => (
              <span className="target" key={`${tg.value}|${tg.pathPrefix ?? ''}`}>
                {tg.label ?? tg.value}
                <button type="button" aria-label={t('editor.removeAria', { host: tg.value })} onClick={() => removeTarget(tg)}>
                  ×
                </button>
              </span>
            ))}
          </div>
          <div className="row">
            <input
              type="text"
              value={site}
              placeholder={t('editor.sitePlaceholder')}
              onChange={(e) => {
                setSite(e.target.value)
                setSiteError('')
              }}
              onKeyDown={(e) => e.key === 'Enter' && submitSite()}
            />
            <button type="button" className="btn" aria-label={t('editor.addSiteAria')} onClick={submitSite}>
              {t('common.add')}
            </button>
          </div>
          {siteError && (
            <span className="small" style={{ color: 'var(--danger)' }}>
              {siteError}
            </span>
          )}
          <span className="small muted">{t('editor.siteHint')}</span>
          {presetsLeft.length > 0 && (
            <div className="chips">
              {presetsLeft.map((p) => (
                <button
                  type="button"
                  className="chip"
                  key={p.nameKey}
                  title={p.hosts.join(', ')}
                  aria-pressed={false}
                  onClick={() => addPreset(p.hosts, t(p.nameKey))}
                >
                  + {t(p.nameKey)}
                </button>
              ))}
            </div>
          )}
        </div>

        <div className="stack-sm">
          <span className="section-title">{t('editor.mode')}</span>
          <div className="seg">
            {(['time', 'goal', 'ask'] as RuleMode[]).map((m) => (
              <button type="button" key={m} aria-pressed={draft.mode === m} onClick={() => set('mode', m)}>
                {modeLabel(m)}
              </button>
            ))}
          </div>
          <span className="small muted">{t(`editor.modeHint.${draft.mode}`)}</span>
        </div>

        {draft.mode !== 'goal' && (
          <div className="stack">
            <div className="stack-sm">
              <span className="section-title">{t('editor.durations')}</span>
              <div className="chips">
                {union(DURATION_POOL, draft.durationOptionsMin).map((m) => (
                  <button
                    type="button"
                    className="chip"
                    key={m}
                    aria-pressed={draft.durationOptionsMin.includes(m)}
                    onClick={() => toggleDuration(m)}
                  >
                    {formatMinutes(m)}
                  </button>
                ))}
              </div>
            </div>
            <div className="row wrap">
              <label className="field grow">
                {t('editor.defaultSel')}
                <select value={draft.defaultDurationMin} onChange={(e) => set('defaultDurationMin', Number(e.target.value))}>
                  {draft.durationOptionsMin.map((m) => (
                    <option key={m} value={m}>
                      {formatMinutes(m)}
                    </option>
                  ))}
                </select>
              </label>
              <label className="field grow">
                {t('editor.lockAfter')}
                <select value={draft.lockoutMin} onChange={(e) => set('lockoutMin', Number(e.target.value))}>
                  {union(LOCKOUT_POOL, [draft.lockoutMin]).map((m) => (
                    <option key={m} value={m}>
                      {m === 0 ? t('editor.noLock') : formatMinutes(m)}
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
              <span className="section-title">{t('editor.intervalCap')}</span>
              <div className="chips">
                {union(CHECKIN_OPTIONS_MIN, [draft.checkInIntervalMin]).map((m) => (
                  <button
                    type="button"
                    className="chip"
                    key={m}
                    aria-pressed={draft.checkInIntervalMin === m}
                    onClick={() => set('checkInIntervalMin', m)}
                  >
                    {formatMinutes(m)}
                  </button>
                ))}
              </div>
            </div>
            <label className="field">
              {t('editor.escalateAfter')}
              <select value={draft.maxNotDoneCount} onChange={(e) => set('maxNotDoneCount', Number(e.target.value))}>
                {union([1, 2, 3, 4, 5, 6, 8, 10], [draft.maxNotDoneCount]).map((n) => (
                  <option key={n} value={n}>
                    {t('fmt.times', { n })}
                  </option>
                ))}
              </select>
              <span className="hint">{t('editor.escalateHint')}</span>
            </label>
          </div>
        )}

        <div className="row wrap">
          <label className="field grow">
            {t('editor.keepSession')}
            <select value={draft.graceLeaveSec} onChange={(e) => set('graceLeaveSec', Number(e.target.value))}>
              {union(GRACE_POOL, [draft.graceLeaveSec]).map((s) => (
                <option key={s} value={s}>
                  {s === 0 ? t('editor.endNow') : formatSeconds(s)}
                </option>
              ))}
            </select>
            <span className="hint">{t('editor.keepHint')}</span>
          </label>
        </div>

        <div className="stack-sm">
          <span className="section-title">{t('editor.bypass')}</span>
          <div className="seg">
            {(['none', 'friction', 'relaxed'] as Strictness[]).map((s) => (
              <button type="button" key={s} aria-pressed={draft.strictness === s} onClick={() => set('strictness', s)}>
                {strictnessLabel(s)}
              </button>
            ))}
          </div>
          <span className="small muted">{strictnessHint(draft.strictness)}</span>
        </div>

        {error && <div className="banner banner-danger">{error}</div>}

        <div className="row modal-actions">
          <button type="button" className="btn" onClick={onClose}>
            {t('common.cancel')}
          </button>
          <button type="button" className="btn btn-primary" disabled={busy} onClick={save}>
            {t('common.save')}
          </button>
        </div>
      </div>
    </div>
  )
}
