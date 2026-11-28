import { useRef, useState } from 'react'
import { send } from '@/engine/messages'
import type { AppState } from '@/engine/types'
import { errorText } from '@/ui/errors'
import { formatCountdown, formatMinutes } from '@/ui/format'
import { useNow } from '@/ui/hooks'

const COOLDOWN_POOL = [0, 5, 10, 15, 30, 60, 120]

export default function SettingsPanel({ state, notify }: { state: AppState; notify: (m: string) => void }) {
  const { settings } = state
  const now = useNow(1000)
  const fileRef = useRef<HTMLInputElement>(null)
  const [cooldown, setCooldown] = useState(settings.cooldownMin)

  const saveCooldown = async (value: number) => {
    setCooldown(value)
    const res = await send({ type: 'settings:save', draft: { ...settings, cooldownMin: value } })
    if (!res.ok) return notify(errorText(res))
    notify(res.settings.pendingCooldown ? `已记录,等 ${formatMinutes(settings.cooldownMin)} 后才会缩短` : '已保存')
  }

  const toggleNotifications = async (enabled: boolean) => {
    const res = await send({ type: 'settings:save', draft: { ...settings, notificationsEnabled: enabled } })
    notify(res.ok ? '已保存' : errorText(res))
  }

  const exportData = async () => {
    const { json } = await send({ type: 'data:export' })
    const url = URL.createObjectURL(new Blob([json], { type: 'application/json' }))
    const a = document.createElement('a')
    a.href = url
    a.download = `focus-gate-${new Date().toISOString().slice(0, 10)}.json`
    a.click()
    URL.revokeObjectURL(url)
  }

  const importFile = async (file: File | undefined) => {
    if (!file) return
    const res = await send({ type: 'data:import', json: await file.text() })
    notify(res.ok ? `已导入 ${res.rules} 条规则、${res.sessions} 条记录` : errorText(res))
    if (fileRef.current) fileRef.current.value = ''
  }

  const pending = settings.pendingCooldown
  const options = [...new Set([...COOLDOWN_POOL, settings.cooldownMin])].sort((a, b) => a - b)

  return (
    <div className="stack">
      <div className="panel stack">
        <h3>放宽限制的冷静期</h3>
        <p className="muted small">
          收紧规则(更短时长、更长锁定等)立即生效;放宽规则(停用、删除、加长时长等)要等冷静期过后才生效,防止冲动时直接改掉。
        </p>
        <select style={{ maxWidth: 220 }} value={cooldown} onChange={(e) => saveCooldown(Number(e.target.value))}>
          {options.map((m) => (
            <option key={m} value={m}>
              {m === 0 ? '无冷静期' : formatMinutes(m)}
            </option>
          ))}
        </select>
        {pending && (
          <div className="banner banner-warn">
            冷静期将缩短为 {pending.value === 0 ? '无' : formatMinutes(pending.value)},{formatCountdown(pending.effectiveAt - now)} 后生效。
          </div>
        )}
      </div>

      <div className="panel row-between">
        <div className="stack-sm">
          <h3>通知提醒</h3>
          <span className="muted small">目标询问时,如果你不在目标页面,用系统通知提醒你。</span>
        </div>
        <label className="switch">
          <input type="checkbox" checked={settings.notificationsEnabled} onChange={(e) => toggleNotifications(e.target.checked)} aria-label="通知提醒" />
          <span />
        </label>
      </div>

      <div className="panel stack">
        <h3>备份与迁移</h3>
        <p className="muted small">规则和历史记录只保存在本机。可以导出成文件,在别的浏览器里导入。导入的放宽改动同样要经过冷静期。</p>
        <div className="row">
          <button type="button" className="btn" onClick={exportData}>
            导出数据
          </button>
          <button type="button" className="btn" onClick={() => fileRef.current?.click()}>
            导入数据
          </button>
          <input ref={fileRef} type="file" accept="application/json,.json" hidden onChange={(e) => importFile(e.target.files?.[0])} />
        </div>
      </div>

      <div className="panel stack">
        <h3>关于限制</h3>
        <ul className="muted small" style={{ margin: 0, paddingLeft: 18 }}>
          <li>这是自我约束工具,不是家长控制:在 chrome://extensions 里停用或卸载本扩展,拦截就会失效。</li>
          <li>只拦截主页面的打开(地址栏、点链接、刷新),不拦截页面内嵌的视频等子资源。</li>
          <li>到期拦截最多可能晚几十秒(浏览器闹钟精度),页面里有精确计时作为补充。</li>
          <li>无痕窗口默认不生效,需要在扩展管理页打开“在无痕模式下启用”。</li>
        </ul>
      </div>
    </div>
  )
}
