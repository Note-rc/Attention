import { useEffect, useRef, useState } from 'react'
import { createDefaultRule } from '@/core/constants'
import type { GuardRule, GuardTarget } from '@/core/types'
import { findTargetOwner, normalizeWebInput } from '@/core/webTarget'
import { t } from '@/i18n'
import { useAppState } from '@/ui/hooks'
import Logo from '@/ui/Logo'
import { parseOptionsHash } from '@/ui/optionsHash'
import RuleEditor from './RuleEditor'
import RulesPanel from './RulesPanel'
import SettingsPanel from './SettingsPanel'
import StatsPanel from './StatsPanel'

type Tab = 'rules' | 'stats' | 'settings'

const TAB_IDS: Tab[] = ['rules', 'stats', 'settings']

/**
 * rule: 编辑器里的规则
 * isNew: 是否新建
 * addTarget: 打开时预先加入的网站,仅“加入已有规则”时有
 */
interface EditorSeed {
  rule: GuardRule
  isNew: boolean
  addTarget?: GuardTarget
}

export default function App() {
  const state = useAppState()
  const [tab, setTab] = useState<Tab>('rules')
  const [editor, setEditor] = useState<EditorSeed | null>(null)
  const [toast, setToast] = useState('')
  const hashHandled = useRef(false)

  const notify = (message: string) => {
    setToast(message)
    setTimeout(() => setToast(''), 3500)
  }

  const newRule = (host?: string): EditorSeed => {
    const rule = createDefaultRule(crypto.randomUUID(), state?.deviceId ?? '', Date.now(), t('options.defaultRuleName'))
    if (host) {
      const r = normalizeWebInput(host)
      if (r.ok) {
        rule.name = r.host
        rule.targets = [{ kind: 'web', value: r.host, pathPrefix: r.pathPrefix, label: r.host, addedAt: Date.now() }]
      }
    }
    return { rule, isNew: true }
  }

  // 把网站加入已有规则:打开该规则的编辑器,网站已预先加进去,保存后才生效
  const addToRule = (host: string, ruleId: string): EditorSeed | null => {
    if (!state) return null
    const r = normalizeWebInput(host)
    if (!r.ok) return null
    const candidate = { kind: 'web' as const, value: r.host, pathPrefix: r.pathPrefix }
    const owner = findTargetOwner(state.rules, candidate)
    if (owner) {
      notify(t('options.alreadyIn', { host: r.host, rule: owner.name }))
      return null
    }
    const rule = state.rules.find((x) => x.id === ruleId && !x.deleted)
    if (!rule) {
      notify(t('options.ruleMissing'))
      return newRule(host)
    }
    const addTarget: GuardTarget = { ...candidate, label: r.pathPrefix ? `${r.host}${r.pathPrefix}` : r.host, addedAt: Date.now() }
    return { rule, isNew: false, addTarget }
  }

  // 从弹窗的“加入守门”跳转过来:#new=<域名> 新建规则,#add=<域名>&rule=<规则ID> 加入已有规则
  useEffect(() => {
    if (!state || hashHandled.current) return
    hashHandled.current = true
    const intent = parseOptionsHash(location.hash)
    if (!intent) return
    // 清掉 hash,避免刷新页面时又重复打开编辑器
    history.replaceState(null, '', location.pathname + location.search)
    setEditor(intent.kind === 'new' ? newRule(intent.host) : addToRule(intent.host, intent.ruleId))
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [state])

  if (!state) return <div className="shell muted">{t('common.loading')}</div>

  return (
    <div className="shell">
      <header className="hero">
        <Logo size={52} />
        <div className="stack-sm">
          <h1>{t('app.name')}</h1>
          <p className="muted">{t('app.tagline')}</p>
        </div>
      </header>

      <div className="tabs" role="tablist">
        {TAB_IDS.map((id) => (
          <button type="button" role="tab" key={id} aria-selected={tab === id} onClick={() => setTab(id)}>
            {t(`tab.${id}`)}
          </button>
        ))}
      </div>

      {tab === 'rules' && (
        <RulesPanel
          state={state}
          notify={notify}
          onNew={() => setEditor(newRule())}
          onEdit={(rule) => setEditor({ rule, isNew: false })}
        />
      )}
      {tab === 'stats' && <StatsPanel state={state} />}
      {tab === 'settings' && <SettingsPanel state={state} notify={notify} />}

      {editor && (
        <RuleEditor
          key={editor.rule.id}
          initial={editor.rule}
          isNew={editor.isNew}
          preAdded={editor.addTarget}
          state={state}
          onClose={() => setEditor(null)}
          onSaved={notify}
        />
      )}
      {toast && <div className="toast">{toast}</div>}
    </div>
  )
}
