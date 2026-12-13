import { GuardRule, Settings, Strictness } from './Types'

// 常量,与 docs/spec/data-model.md 保持一致。

export const SCHEMA_VERSION: number = 1
export const MINUTE_MS: number = 60_000
export const DAY_MS: number = 86_400_000

export const GOAL_MIN_LENGTH: number = 2
export const CHECKIN_OPTIONS_MIN: number[] = [5, 10, 15, 30]
export const CHECKIN_REPROMPT_MS: number = 120_000
export const ESCALATE_MIN_INTERVAL_MIN: number = 1
export const EMERGENCY_UNLOCK_MIN: number = 5
/** 按使用量计时的会话兜底时限:超过这么久额度仍没用完(期间没打开过所选应用),会话按普通结束处理 */
export const USAGE_SESSION_MAX_MS: number = DAY_MS

export function emergencyLimitPerDay(strictness: Strictness): number {
  if (strictness === 'none') return 0
  if (strictness === 'friction') return 1
  return 3
}

/**
 * 创建带默认值的新规则
 * id: 规则 ID
 * deviceId: 当前设备标识
 * now: 当前时间戳
 * name: 规则名称
 */
export function createDefaultRule(id: string, deviceId: string, now: number, name: string = '新规则'): GuardRule {
  return {
    id,
    name,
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
    notificationsEnabled: true,
    deviceId,
    schemaVersion: SCHEMA_VERSION,
    updatedAt: now,
    deleted: false,
  }
}
