import type { GuardRule, Settings, Strictness } from './types'

// 常量,与 docs/spec/data-model.md 保持一致。

export const SCHEMA_VERSION = 1
export const MINUTE_MS = 60_000
export const DAY_MS = 86_400_000

export const GOAL_MIN_LENGTH = 4
export const CHECKIN_OPTIONS_MIN = [5, 10, 15, 30]
export const CHECKIN_REPROMPT_MS = 120_000
export const ESCALATE_MIN_INTERVAL_MIN = 1
export const EMERGENCY_UNLOCK_MIN = 5
export const DEFAULT_COOLDOWN_MIN = 10

export const EMERGENCY_LIMIT_PER_DAY: Record<Strictness, number> = {
  none: 0,
  friction: 1,
  relaxed: 3,
}

/**
 * 创建带默认值的新规则
 * id: 规则 ID
 * deviceId: 当前设备标识
 * now: 当前时间戳
 */
export function createDefaultRule(id: string, deviceId: string, now: number): GuardRule {
  return {
    id,
    name: '新规则',
    targets: [],
    enabled: true,
    mode: 'ask',
    defaultDurationMin: 15,
    durationOptionsMin: [5, 10, 15, 30],
    lockoutMin: 30,
    checkInIntervalMin: 15,
    graceLeaveSec: 600,
    maxNotDoneCount: 3,
    strictness: 'friction',
    deviceId,
    schemaVersion: SCHEMA_VERSION,
    updatedAt: now,
    deleted: false,
  }
}

/**
 * 创建带默认值的全局设置
 * deviceId: 当前设备标识
 * now: 当前时间戳
 */
export function createDefaultSettings(deviceId: string, now: number): Settings {
  return {
    cooldownMin: DEFAULT_COOLDOWN_MIN,
    notificationsEnabled: true,
    deviceId,
    schemaVersion: SCHEMA_VERSION,
    updatedAt: now,
    deleted: false,
  }
}
