import { GuardRule, GuardTarget } from './Types'
import { goalLength } from './Fsm'

// 规则草稿校验(ArkTS 严格模式),与 Android Validate.kt / Chrome validate.ts 的错误码一致。
// 鸿蒙目标是仅本设备有效的应用 token:同一规则内重复、被别的规则占用都会被拒绝;其他类型的目标原样保留。

/** 规则名称最大长度(按 Unicode 码点计) */
export const RULE_NAME_MAX: number = 30

/** 校验错误码 */
export type ValidationError =
  | 'name_empty'
  | 'name_too_long'
  | 'interval_invalid'
  | 'grace_invalid'
  | 'max_not_done_invalid'
  | 'target_duplicate'
  | 'target_conflict'

/**
 * ok: 是否通过
 * rule: 通过时返回规范化后的规则(名称去空白)
 * error: 未通过时的错误码
 * detail: 错误细节;冲突时为占用该目标的规则名称,重复时为重复的 token
 */
export interface ValidateResult {
  ok: boolean
  rule?: GuardRule
  error?: ValidationError
  detail?: string
}

function isIntInRange(n: number, min: number, max: number): boolean {
  return Number.isInteger(n) && n >= min && n <= max
}

function fail(error: ValidationError, detail?: string): ValidateResult {
  const result: ValidateResult = { ok: false, error: error }
  if (detail !== undefined) result.detail = detail
  return result
}

function targetKey(target: GuardTarget): string {
  return `${target.kind}:${target.value}`
}

/**
 * 找到占用该目标的规则(跳过已删除的规则和被排除的规则),没有返回 undefined
 * rules: 全部规则
 * candidate: 待检查的目标
 * excludeRuleId: 排除的规则 ID,编辑规则自己时传入
 */
export function findTargetOwner(rules: GuardRule[], candidate: GuardTarget, excludeRuleId?: string): GuardRule | undefined {
  const key = targetKey(candidate)
  for (const rule of rules) {
    if (rule.deleted || rule.id === excludeRuleId) continue
    for (const target of rule.targets) {
      if (targetKey(target) === key) return rule
    }
  }
  return undefined
}

/** 复制规则(ArkTS 不支持对象展开),字段逐个拷贝 */
export function copyRule(rule: GuardRule): GuardRule {
  const targets: GuardTarget[] = []
  for (const t of rule.targets) {
    targets.push(copyTarget(t))
  }
  return {
    id: rule.id,
    name: rule.name,
    targets: targets,
    enabled: rule.enabled,
    checkInIntervalMin: rule.checkInIntervalMin,
    graceLeaveSec: rule.graceLeaveSec,
    maxNotDoneCount: rule.maxNotDoneCount,
    deviceId: rule.deviceId,
    schemaVersion: rule.schemaVersion,
    updatedAt: rule.updatedAt,
    deleted: rule.deleted,
  }
}

function copyTarget(t: GuardTarget): GuardTarget {
  const copy: GuardTarget = { kind: t.kind, value: t.value, addedAt: t.addedAt }
  if (t.label !== undefined) copy.label = t.label
  if (t.pathPrefix !== undefined) copy.pathPrefix = t.pathPrefix
  return copy
}

/**
 * 校验并规范化规则草稿:名称去空白,鸿蒙目标检查重复和冲突。
 * 不修改入参;通过时返回的规则是新对象。
 * draft: 草稿
 * allRules: 当前全部规则(含草稿对应的已有规则,按 ID 排除)
 */
export function validateRuleDraft(draft: GuardRule, allRules: GuardRule[]): ValidateResult {
  const name = draft.name.trim()
  if (name.length === 0) return fail('name_empty')
  if (goalLength(name) > RULE_NAME_MAX) return fail('name_too_long')

  if (!isIntInRange(draft.checkInIntervalMin, 1, 120)) return fail('interval_invalid')
  if (!isIntInRange(draft.graceLeaveSec, 0, 3600)) return fail('grace_invalid')
  if (!isIntInRange(draft.maxNotDoneCount, 1, 20)) return fail('max_not_done_invalid')

  const targets: GuardTarget[] = []
  const seen: string[] = []
  for (const t of draft.targets) {
    if (t.kind !== 'harmony') {
      targets.push(copyTarget(t))
      continue
    }
    if (seen.indexOf(t.value) >= 0) return fail('target_duplicate', t.value)
    seen.push(t.value)
    const owner = findTargetOwner(allRules, t, draft.id)
    if (owner !== undefined) return fail('target_conflict', owner.name)
    targets.push(copyTarget(t))
  }

  const rule = copyRule(draft)
  rule.name = name
  rule.targets = targets
  return { ok: true, rule: rule }
}
