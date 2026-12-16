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

/** 规则上已经移除的字段:冷静期的待生效改动,以及时长、锁定、绕过强度和守门模式 */
const LEGACY_RULE_FIELDS = [
  'pendingChange',
  'mode',
  'defaultDurationMin',
  'durationOptionsMin',
  'lockoutMin',
  'strictness',
] as const

/**
 * 去掉旧版本留下的字段:冷静期、限定时长、锁定与紧急解锁功能都已经移除。
 * 旧的“时间控制”和“每次询问”规则因此直接成为普通规则。没有这些字段时原样返回同一个对象。
 */
export function dropLegacyRule(rule: GuardRule): GuardRule {
  if (!LEGACY_RULE_FIELDS.some((k) => k in rule)) return rule
  const rest: Record<string, unknown> = { ...rule }
  for (const k of LEGACY_RULE_FIELDS) delete rest[k]
  return rest as unknown as GuardRule
}

/**
 * 旧版本的时间控制会话:mode 为 time,状态为 expired,或没有目标文本。
 * 限定时长功能已经移除,这类会话读取时直接丢弃,不做迁移。
 */
export function isLegacySession(session: unknown): boolean {
  if (typeof session !== 'object' || session === null) return false
  const s = session as { mode?: unknown; status?: unknown; goalText?: unknown }
  return s.mode === 'time' || s.status === 'expired' || typeof s.goalText !== 'string'
}

/** 去掉运行态里旧版的锁定与紧急解锁字段;进行中的会话是旧版时间控制会话时一并丢弃 */
export function dropLegacyRuntime(rt: RuleRuntime): RuleRuntime {
  const raw = rt as RuleRuntime & { lockedUntil?: unknown; emergencyDay?: unknown; emergencyUsed?: unknown }
  const legacySession = raw.session !== undefined && isLegacySession(raw.session)
  if (!legacySession && !('lockedUntil' in raw) && !('emergencyDay' in raw) && !('emergencyUsed' in raw)) return rt
  const { lockedUntil: _l, emergencyDay: _d, emergencyUsed: _u, ...rest } = raw
  if (legacySession) delete rest.session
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

function loadRuntime(stored: Record<string, RuleRuntime> | undefined): Record<string, RuleRuntime> {
  const out: Record<string, RuleRuntime> = {}
  for (const [ruleId, rt] of Object.entries(stored ?? {})) {
    const cleaned = dropLegacyRuntime(rt)
    // 只剩一个空壳(旧的锁定记录)的运行态没有保留价值
    if (cleaned.session) out[ruleId] = cleaned
  }
  return out
}

/** 读取全部状态;缺失的项用默认值补齐(首次运行时生成设备标识) */
export async function loadState(kv: KV, now: number, uuid: () => string): Promise<AppState> {
  const raw = await kv.getMany(Object.values(KEYS))
  const deviceId = (raw[KEYS.deviceId] as string | undefined) ?? uuid()
  const stored = raw[KEYS.settings] as Settings | undefined
  const settings = stored ? dropLegacySettings(stored) : createDefaultSettings(deviceId, now)
  return {
    rules: ((raw[KEYS.rules] as GuardRule[] | undefined) ?? []).map(dropLegacyRule),
    runtime: loadRuntime(raw[KEYS.runtime] as Record<string, RuleRuntime> | undefined),
    sessions: ((raw[KEYS.sessions] as Session[] | undefined) ?? []).filter((s) => !isLegacySession(s)).map(migrateSession),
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
