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

/**
 * 去掉旧版本留下的字段:冷静期功能已经移除,规则上待生效的改动和设置里的冷静期不再使用。
 * 没有这些字段时原样返回同一个对象。
 */
export function dropLegacyRule(rule: GuardRule): GuardRule {
  if (!('pendingChange' in rule)) return rule
  const { pendingChange: _pending, ...rest } = rule as GuardRule & { pendingChange?: unknown }
  return rest
}

export function dropLegacySettings(settings: Settings): Settings {
  if (!('cooldownMin' in settings) && !('pendingCooldown' in settings)) return settings
  const { cooldownMin: _cooldown, pendingCooldown: _pending, ...rest } = settings as Settings & {
    cooldownMin?: unknown
    pendingCooldown?: unknown
  }
  return rest
}

/**
 * 旧版本把用户自己结束的会话分成 completed(已完成)和 abandoned(已放弃),现在统一为 ended。
 * 不是这两个旧值时原样返回同一个对象。
 */
export function migrateSession(session: Session): Session {
  const status = session.status as string
  if (status !== 'completed' && status !== 'abandoned') return session
  return { ...session, status: 'ended' }
}

/** 读取全部状态;缺失的项用默认值补齐(首次运行时生成设备标识) */
export async function loadState(kv: KV, now: number, uuid: () => string): Promise<AppState> {
  const raw = await kv.getMany(Object.values(KEYS))
  const deviceId = (raw[KEYS.deviceId] as string | undefined) ?? uuid()
  const stored = raw[KEYS.settings] as Settings | undefined
  const settings = stored ? dropLegacySettings(stored) : createDefaultSettings(deviceId, now)
  return {
    rules: ((raw[KEYS.rules] as GuardRule[] | undefined) ?? []).map(dropLegacyRule),
    runtime: (raw[KEYS.runtime] as Record<string, RuleRuntime> | undefined) ?? {},
    sessions: ((raw[KEYS.sessions] as Session[] | undefined) ?? []).map(migrateSession),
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
