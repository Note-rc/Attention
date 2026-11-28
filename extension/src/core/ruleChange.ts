import { MINUTE_MS } from './constants'
import { targetKey } from './webTarget'
import type { GuardRule, GuardTarget, PendingChange, Settings } from './types'

// 规则修改:收紧立即生效,放宽走冷静期。规范见 docs/spec/rule-change.md。

type Direction = 'same' | 'tighten' | 'loosen' | 'neutral'

/** 深度相等,对象键顺序无关 */
export function deepEqual(a: unknown, b: unknown): boolean {
  if (a === b) return true
  if (typeof a !== 'object' || typeof b !== 'object' || a === null || b === null) return false
  if (Array.isArray(a) !== Array.isArray(b)) return false
  if (Array.isArray(a) && Array.isArray(b)) {
    return a.length === b.length && a.every((v, i) => deepEqual(v, b[i]))
  }
  const ao = a as Record<string, unknown>
  const bo = b as Record<string, unknown>
  const keys = new Set([...Object.keys(ao), ...Object.keys(bo)])
  for (const k of keys) {
    if (!deepEqual(ao[k], bo[k])) return false
  }
  return true
}

const MODE_RANK = { time: 0, goal: 1, ask: 1 } as const
const STRICTNESS_RANK = { none: 0, friction: 1, relaxed: 2 } as const

function byNumber(cur: number, next: number, biggerIs: 'loosen' | 'tighten'): Direction {
  if (cur === next) return 'same'
  const bigger = next > cur
  return bigger === (biggerIs === 'loosen') ? 'loosen' : 'tighten'
}

function byRank(curRank: number, nextRank: number): Direction {
  if (curRank === nextRank) return 'neutral'
  return nextRank > curRank ? 'loosen' : 'tighten'
}

function maxOf(values: number[]): number {
  return values.length === 0 ? 0 : Math.max(...values)
}

/** 标量字段的松紧判定 */
const CLASSIFIERS = {
  name: (c: string, n: string): Direction => (c === n ? 'same' : 'neutral'),
  defaultDurationMin: (c: number, n: number): Direction => (c === n ? 'same' : 'neutral'),
  enabled: (c: boolean, n: boolean): Direction => (c === n ? 'same' : c ? 'loosen' : 'tighten'),
  deleted: (c: boolean, n: boolean): Direction => (c === n ? 'same' : c ? 'tighten' : 'loosen'),
  mode: (c: GuardRule['mode'], n: GuardRule['mode']): Direction =>
    c === n ? 'same' : byRank(MODE_RANK[c], MODE_RANK[n]),
  durationOptionsMin: (c: number[], n: number[]): Direction => {
    const sc = [...c].sort((a, b) => a - b)
    const sn = [...n].sort((a, b) => a - b)
    if (deepEqual(sc, sn)) return 'same'
    const mc = maxOf(c)
    const mn = maxOf(n)
    if (mc === mn) return 'neutral'
    return mn > mc ? 'loosen' : 'tighten'
  },
  lockoutMin: (c: number, n: number): Direction => byNumber(c, n, 'tighten'),
  checkInIntervalMin: (c: number, n: number): Direction => byNumber(c, n, 'loosen'),
  graceLeaveSec: (c: number, n: number): Direction => byNumber(c, n, 'loosen'),
  maxNotDoneCount: (c: number, n: number): Direction => byNumber(c, n, 'loosen'),
  strictness: (c: GuardRule['strictness'], n: GuardRule['strictness']): Direction =>
    c === n ? 'same' : byRank(STRICTNESS_RANK[c], STRICTNESS_RANK[n]),
} as const

type ScalarField = keyof typeof CLASSIFIERS
const SCALAR_FIELDS = Object.keys(CLASSIFIERS) as ScalarField[]

function setField<K extends keyof GuardRule>(target: Partial<GuardRule>, key: K, value: GuardRule[K]): void {
  target[key] = value
}

function classify(field: ScalarField, cur: GuardRule, next: GuardRule): Direction {
  const fn = CLASSIFIERS[field] as (c: unknown, n: unknown) => Direction
  return fn(cur[field], next[field])
}

/** 去掉 pendingChange 字段 */
function withoutPending(rule: GuardRule): GuardRule {
  const { pendingChange: _pending, ...rest } = rule
  return rest
}

/**
 * ctx.deviceId: 当前设备标识
 * ctx.cooldownMin: 放宽规则的冷静期(分钟)
 */
export interface RuleEditContext {
  deviceId: string
  cooldownMin: number
}

/** 计算一次规则编辑的结果:收紧和中性的立即生效,放宽的进入 pendingChange */
export function planRuleEdit(
  current: GuardRule | null,
  draft: GuardRule,
  now: number,
  ctx: RuleEditContext,
): GuardRule {
  if (!current) {
    return { ...withoutPending(draft), updatedAt: now, deviceId: ctx.deviceId }
  }

  let immediate: GuardRule = { ...current }
  const patch: Partial<GuardRule> = {}

  for (const field of SCALAR_FIELDS) {
    const dir = classify(field, current, draft)
    if (dir === 'same') continue
    if (dir === 'loosen') setField(patch, field, draft[field])
    else setField(immediate, field, draft[field])
  }

  // 目标列表:添加立即生效,删除进入待生效补丁
  const curKeys = new Set(current.targets.map(targetKey))
  const draftKeys = new Set(draft.targets.map(targetKey))
  const added: GuardTarget[] = draft.targets.filter((t) => !curKeys.has(targetKey(t)))
  const removed = current.targets.filter((t) => !draftKeys.has(targetKey(t)))
  immediate.targets = [...current.targets, ...added]
  if (removed.length > 0) patch.targets = draft.targets

  let pending: PendingChange | undefined
  if (Object.keys(patch).length > 0) {
    if (ctx.cooldownMin === 0) {
      immediate = { ...immediate, ...patch }
    } else {
      const existing = current.pendingChange
      const effectiveAt =
        existing && deepEqual(existing.patch, patch) ? existing.effectiveAt : now + ctx.cooldownMin * MINUTE_MS
      pending = { patch, effectiveAt }
    }
  }

  immediate = withoutPending(immediate)
  if (pending) immediate.pendingChange = pending

  // 没有任何实际变化时原样返回,避免无意义地刷新 updatedAt
  if (deepEqual(immediate, current)) return current
  return { ...immediate, updatedAt: now, deviceId: ctx.deviceId }
}

/** 应用已到生效时间的待生效改动 */
export function applyDuePending(rule: GuardRule, now: number): GuardRule {
  const pending = rule.pendingChange
  if (!pending || pending.effectiveAt > now) return rule
  return { ...withoutPending(rule), ...pending.patch, updatedAt: now }
}

/** 界面编辑用的视图:把待生效补丁叠加到规则上(保留 pendingChange 字段) */
export function effectiveView(rule: GuardRule): GuardRule {
  return rule.pendingChange ? { ...rule, ...rule.pendingChange.patch } : rule
}

/**
 * ctx.deviceId: 当前设备标识
 */
export interface SettingsEditContext {
  deviceId: string
}

/** 计算一次设置编辑的结果:缩短冷静期属于放宽,要用旧冷静期等待 */
export function planSettingsEdit(
  current: Settings,
  draft: Settings,
  now: number,
  ctx: SettingsEditContext,
): Settings {
  const { pendingCooldown: _pending, ...base } = current
  let next: Settings = { ...base, notificationsEnabled: draft.notificationsEnabled }

  if (draft.cooldownMin < current.cooldownMin) {
    if (current.cooldownMin === 0) {
      next.cooldownMin = draft.cooldownMin
    } else {
      next.cooldownMin = current.cooldownMin
      const existing = current.pendingCooldown
      next.pendingCooldown = {
        value: draft.cooldownMin,
        effectiveAt:
          existing && existing.value === draft.cooldownMin
            ? existing.effectiveAt
            : now + current.cooldownMin * MINUTE_MS,
      }
    }
  } else {
    next.cooldownMin = draft.cooldownMin
  }

  if (deepEqual(next, current)) return current
  next = { ...next, updatedAt: now, deviceId: ctx.deviceId }
  return next
}

/** 应用已到生效时间的冷静期缩短 */
export function applyDueSettings(settings: Settings, now: number): Settings {
  const pending = settings.pendingCooldown
  if (!pending || pending.effectiveAt > now) return settings
  const { pendingCooldown: _pending, ...rest } = settings
  return { ...rest, cooldownMin: pending.value, updatedAt: now }
}
