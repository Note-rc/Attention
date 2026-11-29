import { useRef, useState } from 'react'
import { send } from '@/engine/messages'
import type { AppState } from '@/engine/types'
import { getLocalePref, saveLocalePref, t, type LocalePref } from '@/i18n'
import { errorText } from '@/ui/errors'

export default function SettingsPanel({ state, notify }: { state: AppState; notify: (m: string) => void }) {
  const { settings } = state
  const fileRef = useRef<HTMLInputElement>(null)
  const [language, setLanguage] = useState<LocalePref>(getLocalePref())

  const toggleNotifications = async (enabled: boolean) => {
    const res = await send({ type: 'settings:save', draft: { ...settings, notificationsEnabled: enabled } })
    notify(res.ok ? t('common.saved') : errorText(res))
  }

  // 语言只是本设备的界面偏好,保存后刷新页面让所有文案一起切换
  const changeLanguage = async (next: LocalePref) => {
    setLanguage(next)
    await saveLocalePref(next)
    location.reload()
  }

  const exportData = async () => {
    const { json } = await send({ type: 'data:export' })
    const url = URL.createObjectURL(new Blob([json], { type: 'application/json' }))
    const a = document.createElement('a')
    a.href = url
    a.download = `attention-${new Date().toISOString().slice(0, 10)}.json`
    a.click()
    URL.revokeObjectURL(url)
  }

  const importFile = async (file: File | undefined) => {
    if (!file) return
    const res = await send({ type: 'data:import', json: await file.text() })
    notify(res.ok ? t('settings.imported', { rules: res.rules, sessions: res.sessions }) : errorText(res))
    if (fileRef.current) fileRef.current.value = ''
  }

  return (
    <div className="stack">
      <div className="panel stack">
        <h3>{t('settings.aboutTitle')}</h3>
        <p className="muted small">{t('settings.aboutBody')}</p>
        <ul className="muted small" style={{ margin: 0, paddingLeft: 18 }}>
          <li>{t('settings.about1')}</li>
          <li>{t('settings.about2')}</li>
          <li>{t('settings.about3')}</li>
        </ul>
      </div>

      <div className="panel stack">
        <h3>{t('settings.languageTitle')}</h3>
        <p className="muted small">{t('settings.languageBody')}</p>
        <select
          style={{ maxWidth: 220 }}
          value={language}
          aria-label={t('settings.languageTitle')}
          onChange={(e) => changeLanguage(e.target.value as LocalePref)}
        >
          <option value="auto">{t('settings.language.auto')}</option>
          <option value="zh">中文</option>
          <option value="en">English</option>
        </select>
      </div>

      <div className="panel row-between">
        <div className="stack-sm">
          <h3>{t('settings.notifyTitle')}</h3>
          <span className="muted small">{t('settings.notifyBody')}</span>
        </div>
        <label className="switch">
          <input
            type="checkbox"
            checked={settings.notificationsEnabled}
            onChange={(e) => toggleNotifications(e.target.checked)}
            aria-label={t('settings.notifyTitle')}
          />
          <span />
        </label>
      </div>

      <div className="panel stack">
        <h3>{t('settings.backupTitle')}</h3>
        <p className="muted small">{t('settings.backupBody')}</p>
        <div className="row">
          <button type="button" className="btn" onClick={exportData}>
            {t('settings.export')}
          </button>
          <button type="button" className="btn" onClick={() => fileRef.current?.click()}>
            {t('settings.import')}
          </button>
          <input ref={fileRef} type="file" accept="application/json,.json" hidden onChange={(e) => importFile(e.target.files?.[0])} />
        </div>
      </div>

      <div className="panel stack">
        <h3>{t('settings.limitsTitle')}</h3>
        <ul className="muted small" style={{ margin: 0, paddingLeft: 18 }}>
          <li>{t('settings.limit1')}</li>
          <li>{t('settings.limit2')}</li>
          <li>{t('settings.limit3')}</li>
          <li>{t('settings.limit4')}</li>
        </ul>
      </div>
    </div>
  )
}
