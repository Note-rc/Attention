import { useEffect, useState } from 'react'
import { browser } from 'wxt/browser'
import { createDefaultSettings } from '@/core/constants'
import type { AppState } from '@/engine/types'
import { KEYS } from '@/engine/storage'

async function readState(): Promise<AppState> {
  const raw = await browser.storage.local.get(Object.values(KEYS))
  const deviceId = (raw[KEYS.deviceId] as string | undefined) ?? ''
  return {
    rules: (raw[KEYS.rules] as AppState['rules'] | undefined) ?? [],
    runtime: (raw[KEYS.runtime] as AppState['runtime'] | undefined) ?? {},
    sessions: (raw[KEYS.sessions] as AppState['sessions'] | undefined) ?? [],
    settings: (raw[KEYS.settings] as AppState['settings'] | undefined) ?? createDefaultSettings(deviceId, 0),
    deviceId,
  }
}

/** 订阅 storage.local 里的全部状态,未读取完成时为 null。界面只读,写入都走消息 */
export function useAppState(): AppState | null {
  const [state, setState] = useState<AppState | null>(null)
  useEffect(() => {
    let alive = true
    const load = () => {
      readState().then((s) => {
        if (alive) setState(s)
      })
    }
    load()
    browser.storage.onChanged.addListener(load)
    return () => {
      alive = false
      browser.storage.onChanged.removeListener(load)
    }
  }, [])
  return state
}

/** 按间隔刷新的当前时间戳 */
export function useNow(intervalMs = 1000): number {
  const [now, setNow] = useState(() => Date.now())
  useEffect(() => {
    const id = setInterval(() => setNow(Date.now()), intervalMs)
    return () => clearInterval(id)
  }, [intervalMs])
  return now
}
