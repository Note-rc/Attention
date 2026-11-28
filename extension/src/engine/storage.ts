import { createDefaultSettings } from '@/core/constants'
import type { GuardRule, RuleRuntime, Session, Settings } from '@/core/types'
import type { AppState, KV } from './types'

export const KEYS = {
  rules: 'rules',
  runtime: 'runtime',
  sessions: 'sessions',
  settings: 'settings',
  deviceId: 'deviceId',
} as const

/** 内存存储,用于测试 */
export class MemoryKV implements KV {
  data: Record<string, unknown> = {}
  async getMany(keys: string[]): Promise<Record<string, unknown>> {
    const out: Record<string, unknown> = {}
    for (const k of keys) if (k in this.data) out[k] = structuredClone(this.data[k])
    return out
  }
  async setMany(items: Record<string, unknown>): Promise<void> {
    for (const [k, v] of Object.entries(items)) this.data[k] = structuredClone(v)
  }
}

/** 读取全部状态;缺失的项用默认值补齐(首次运行时生成设备标识) */
export async function loadState(kv: KV, now: number, uuid: () => string): Promise<AppState> {
  const raw = await kv.getMany(Object.values(KEYS))
  const deviceId = (raw[KEYS.deviceId] as string | undefined) ?? uuid()
  const settings = (raw[KEYS.settings] as Settings | undefined) ?? createDefaultSettings(deviceId, now)
  return {
    rules: (raw[KEYS.rules] as GuardRule[] | undefined) ?? [],
    runtime: (raw[KEYS.runtime] as Record<string, RuleRuntime> | undefined) ?? {},
    sessions: (raw[KEYS.sessions] as Session[] | undefined) ?? [],
    settings,
    deviceId,
  }
}

export async function saveState(kv: KV, state: AppState): Promise<void> {
  await kv.setMany({
    [KEYS.rules]: state.rules,
    [KEYS.runtime]: state.runtime,
    [KEYS.sessions]: state.sessions,
    [KEYS.settings]: state.settings,
    [KEYS.deviceId]: state.deviceId,
  })
}
