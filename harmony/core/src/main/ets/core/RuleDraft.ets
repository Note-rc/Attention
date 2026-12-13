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
  | 'duration_options_invalid'
  | 'lockout_invalid'
  | 'interval_invalid'
  | 'grace_invalid'
  | 'max_not_done_invalid'
  | 'target_duplicate'
  | 'target_conflict'

/**
 * ok: 是否通过
 * rule: 通过时返回规范化后的规则(名称去空白,档位去重升序,默认时长落在档位内)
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
    mode: rule.mode,
    defaultDurationMin: rule.defaultDurationMin,
    durationOptionsMin: rule.durationOptionsMin.slice(),
    lockoutMin: rule.lockoutMin,
    checkInIntervalMin: rule.checkInIntervalMin,
    graceLeaveSec: rule.graceLeaveSec,
    maxNotDoneCount: rule.maxNotDoneCount,
    strictness: rule.strictness,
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
 * 校验并规范化规则草稿:档位去重升序,默认时长落在档位内,鸿蒙目标检查重复和冲突。
 * 不修改入参;通过时返回的规则是新对象。
 * draft: 草稿
 * allRules: 当前全部规则(含草稿对应的已有规则,按 ID 排除)
 */
export function validateRuleDraft(draft: GuardRule, allRules: GuardRule[]): ValidateResult {
  const name = draft.name.trim()
  if (name.length === 0) return fail('name_empty')
  if (goalLength(name) > RULE_NAME_MAX) return fail('name_too_long')

  const options: number[] = []
  for (const d of draft.durationOptionsMin) {
    if (options.indexOf(d) < 0) options.push(d)
  }
  options.sort((a: number, b: number) => a - b)
  if (options.length === 0) return fail('duration_options_invalid')
  for (const d of options) {
    if (!isIntInRange(d, 1, 1440)) return fail('duration_options_invalid')
  }
  if (!isIntInRange(draft.lockoutMin, 0, 1440)) return fail('lockout_invalid')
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

  let defaultDuration = options[0]
  if (options.indexOf(draft.defaultDurationMin) >= 0) {
    defaultDuration = draft.defaultDurationMin
  } else {
    for (const d of options) {
      if (d <= draft.defaultDurationMin) defaultDuration = d
    }
  }

  const rule = copyRule(draft)
  rule.name = name
  rule.targets = targets
  rule.durationOptionsMin = options
  rule.defaultDurationMin = defaultDuration
  return { ok: true, rule: rule }
}

/** 规则编辑页「每次最长」的常用候选(分钟),同时也是由上限推导档位时使用的阶梯 */
export const MAX_DURATION_STEPS: number[] = [5, 10, 15, 30, 60]

/**
 * 档位推导的结果
 * options: 可选时长档位(升序去重)
 * defaultMin: 默认选中的时长,一定落在 options 里
 */
export interface DurationPlan {
  options: number[]
  defaultMin: number
}

/**
 * 当前的单次上限,即档位里最大的一档;档位为空时取阶梯里最大的一档
 * options: 规则当前的可选时长档位
 */
export function maxDurationOf(options: number[]): number {
  if (options.length === 0) return MAX_DURATION_STEPS[MAX_DURATION_STEPS.length - 1]
  let top = options[0]
  for (const d of options) {
    if (d > top) top = d
  }
  return top
}

/**
 * 「每次最长」的候选:常用阶梯,再加上规则里已有的上限(自定义档位时它可能不在阶梯里),升序去重
 * options: 规则当前的可选时长档位
 */
export function maxDurationChoices(options: number[]): number[] {
  const out: number[] = MAX_DURATION_STEPS.slice()
  const top = maxDurationOf(options)
  if (out.indexOf(top) < 0) out.push(top)
  out.sort((a: number, b: number) => a - b)
  return out
}

/**
 * 按选定的单次上限推导档位:阶梯里不超过上限的档位,上限不在阶梯里时再补上它。
 * 默认时长尽量保留;原值不在新档位里就取不超过它的最大一档,没有则取第一档(与规则校验的兜底一致)。
 * max: 选定的单次上限(分钟)
 * currentDefault: 规则当前的默认时长(分钟)
 */
export function optionsForMax(max: number, currentDefault: number): DurationPlan {
  const top = Math.max(1, Math.round(max))
  const options: number[] = []
  for (const step of MAX_DURATION_STEPS) {
    if (step <= top) options.push(step)
  }
  if (options.indexOf(top) < 0) options.push(top)
  options.sort((a: number, b: number) => a - b)
  let defaultMin = options[0]
  if (options.indexOf(currentDefault) >= 0) {
    defaultMin = currentDefault
  } else {
    for (const d of options) {
      if (d <= currentDefault) defaultMin = d
    }
  }
  return { options: options, defaultMin: defaultMin }
}
