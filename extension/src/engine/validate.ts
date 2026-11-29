import type { GuardRule, GuardTarget } from '@/core/types'
import { findTargetOwner, normalizeWebInput } from '@/core/webTarget'

export type ValidationError =
  | 'name_empty'
  | 'name_too_long'
  | 'duration_options_invalid'
  | 'lockout_invalid'
  | 'interval_invalid'
  | 'grace_invalid'
  | 'max_not_done_invalid'
  | 'target_invalid'
  | 'target_duplicate'
  | 'target_conflict'

/**
 * ok: 是否通过
 * rule: 规范化后的规则
 * error: 错误码
 * detail: 错误细节(冲突时为占用该目标的规则名称)
 */
export type ValidateResult =
  | { ok: true; rule: GuardRule }
  | { ok: false; error: ValidationError; detail?: string }

const isInt = (n: unknown, min: number, max: number): n is number =>
  typeof n === 'number' && Number.isInteger(n) && n >= min && n <= max

/** 校验并规范化规则草稿:档位去重排序,默认时长落在档位内,网站目标重新规范化并检查冲突 */
export function validateRuleDraft(draft: GuardRule, allRules: GuardRule[]): ValidateResult {
  const name = draft.name.trim()
  if (name === '') return { ok: false, error: 'name_empty' }
  if ([...name].length > 30) return { ok: false, error: 'name_too_long' }

  const options = [...new Set(draft.durationOptionsMin)].sort((a, b) => a - b)
  if (options.length === 0 || !options.every((n) => isInt(n, 1, 1440))) {
    return { ok: false, error: 'duration_options_invalid' }
  }
  if (!isInt(draft.lockoutMin, 0, 1440)) return { ok: false, error: 'lockout_invalid' }
  if (!isInt(draft.checkInIntervalMin, 1, 120)) return { ok: false, error: 'interval_invalid' }
  if (!isInt(draft.graceLeaveSec, 0, 3600)) return { ok: false, error: 'grace_invalid' }
  if (!isInt(draft.maxNotDoneCount, 1, 20)) return { ok: false, error: 'max_not_done_invalid' }

  const targets: GuardTarget[] = []
  const seen = new Set<string>()
  for (const t of draft.targets) {
    if (t.kind !== 'web') {
      targets.push(t)
      continue
    }
    const normalized = normalizeWebInput(`${t.value}${t.pathPrefix ?? ''}`)
    if (!normalized.ok || normalized.host !== t.value || normalized.pathPrefix !== t.pathPrefix) {
      return { ok: false, error: 'target_invalid', detail: `${t.value}${t.pathPrefix ?? ''}` }
    }
    const key = `${t.value}|${t.pathPrefix ?? ''}`
    if (seen.has(key)) return { ok: false, error: 'target_duplicate', detail: key }
    seen.add(key)
    const owner = findTargetOwner(allRules, t, draft.id)
    if (owner) return { ok: false, error: 'target_conflict', detail: owner.name }
    targets.push({ ...t, label: t.label ?? t.value })
  }

  const defaultDurationMin = options.includes(draft.defaultDurationMin)
    ? draft.defaultDurationMin
    : (options.filter((n) => n <= draft.defaultDurationMin).pop() ?? options[0])

  return {
    ok: true,
    rule: { ...draft, name, targets, durationOptionsMin: options, defaultDurationMin },
  }
}

const VALID_MODES = new Set(['time', 'goal', 'ask'])
const VALID_STRICTNESS = new Set(['none', 'friction', 'relaxed'])
const VALID_TARGET_KINDS = new Set(['web', 'android', 'ios', 'harmony'])
const VALID_SESSION_MODES = new Set(['time', 'goal'])
const VALID_SESSION_STATUSES = new Set(['active', 'ended', 'expired'])
const VALID_ANSWERS = new Set(['done', 'notYet', 'giveUp'])

const isRecord = (v: unknown): v is Record<string, unknown> =>
  typeof v === 'object' && v !== null && !Array.isArray(v)

const isFiniteNum = (v: unknown): v is number => typeof v === 'number' && Number.isFinite(v)

const isNonEmptyStr = (v: unknown): v is string => typeof v === 'string' && v.trim() !== ''

function isValidSyncMeta(obj: Record<string, unknown>): boolean {
  return (
    typeof obj.deviceId === 'string' &&
    isFiniteNum(obj.schemaVersion) &&
    isFiniteNum(obj.updatedAt) &&
    typeof obj.deleted === 'boolean'
  )
}

function isValidImportedRule(raw: unknown): raw is GuardRule {
  if (!isRecord(raw) || !isValidSyncMeta(raw)) return false
  if (!isNonEmptyStr(raw.id) || typeof raw.name !== 'string' || typeof raw.enabled !== 'boolean') return false
  if (!raw.deleted) {
    const trimmed = raw.name.trim()
    if (trimmed === '' || [...trimmed].length > 30) return false
  }
  if (typeof raw.mode !== 'string' || !VALID_MODES.has(raw.mode)) return false
  if (typeof raw.strictness !== 'string' || !VALID_STRICTNESS.has(raw.strictness)) return false
  if (!Array.isArray(raw.durationOptionsMin) || raw.durationOptionsMin.length === 0) return false
  if (!raw.durationOptionsMin.every((n) => isInt(n, 1, 1440))) return false
  if (!isInt(raw.defaultDurationMin, 1, 1440)) return false
  if (!isInt(raw.lockoutMin, 0, 1440)) return false
  if (!isInt(raw.checkInIntervalMin, 1, 120)) return false
  if (!isInt(raw.graceLeaveSec, 0, 3600)) return false
  if (!isInt(raw.maxNotDoneCount, 1, 20)) return false
  if (!Array.isArray(raw.targets)) return false
  for (const tg of raw.targets) {
    if (!isRecord(tg)) return false
    if (typeof tg.kind !== 'string' || !VALID_TARGET_KINDS.has(tg.kind)) return false
    if (!isNonEmptyStr(tg.value) || !isFiniteNum(tg.addedAt)) return false
  }
  return true
}

function isValidImportedSession(raw: unknown): boolean {
  if (!isRecord(raw) || !isValidSyncMeta(raw)) return false
  if (!isNonEmptyStr(raw.id) || !isNonEmptyStr(raw.ruleId)) return false
  if (typeof raw.mode !== 'string' || !VALID_SESSION_MODES.has(raw.mode)) return false
  if (typeof raw.status !== 'string' || !VALID_SESSION_STATUSES.has(raw.status)) return false
  if (!isFiniteNum(raw.startedAt)) return false
  if (!Array.isArray(raw.checkIns)) return false
  for (const c of raw.checkIns) {
    if (!isRecord(c) || !isFiniteNum(c.at) || typeof c.answer !== 'string' || !VALID_ANSWERS.has(c.answer)) {
      return false
    }
  }
  return true
}

/**
 * 校验跨设备导入的整份载荷(先由调用方完成旧字段剥离与状态迁移)。
 * 规范见 docs/spec/merge.md:不做跨规则 target_conflict 拒绝,原样保留非本端目标。
 */
export function isValidImportPayload(data: {
  version?: unknown
  rules?: unknown
  sessions?: unknown
  settings?: unknown
}): boolean {
  if (data.version !== 1) return false
  const rules = data.rules ?? []
  const sessions = data.sessions ?? []
  if (!Array.isArray(rules) || !Array.isArray(sessions)) return false
  if (!rules.every(isValidImportedRule)) return false
  if (!sessions.every(isValidImportedSession)) return false
  if (data.settings !== undefined) {
    if (!isRecord(data.settings) || !isValidSyncMeta(data.settings)) return false
    if (typeof data.settings.notificationsEnabled !== 'boolean') return false
  }
  return true
}
