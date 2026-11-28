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
