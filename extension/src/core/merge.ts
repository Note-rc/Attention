import { planRuleEdit, planSettingsEdit, type RuleEditContext } from './ruleChange'
import type { GuardRule, Session, Settings, SyncMeta } from './types'

// 多来源数据合并(JSON 导入,以及以后的同步)。规范见 docs/spec/merge.md。

/** 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜;完全相同取 a */
export function pickNewer<T extends SyncMeta>(a: T, b: T): T {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? a : b
  return a.deviceId >= b.deviceId ? a : b
}

function stripPending(rule: GuardRule): GuardRule {
  const { pendingChange: _pending, ...rest } = rule
  return rest
}

/**
 * 合并规则。远端更新的规则被当成一次编辑:放宽进入本机冷静期,收紧立即生效。
 * 结果保留远端的 updatedAt 和 deviceId,避免同步时来回覆盖。
 */
export function mergeRules(
  local: GuardRule[],
  remote: GuardRule[],
  now: number,
  ctx: RuleEditContext,
): GuardRule[] {
  const result = [...local]
  const indexById = new Map(result.map((r, i) => [r.id, i]))

  for (const r of remote) {
    const idx = indexById.get(r.id)
    if (idx === undefined) {
      indexById.set(r.id, result.length)
      result.push(stripPending(r))
      continue
    }
    const l = result[idx]
    if (pickNewer(l, r) === l) continue
    const edited = planRuleEdit(l, stripPending(r), now, ctx)
    result[idx] = { ...edited, updatedAt: r.updatedAt, deviceId: r.deviceId }
  }
  return result
}

/** 合并已结束的会话:按 id 取并集,同 id 取较新者,远端进行中的会话忽略 */
export function mergeSessions(local: Session[], remote: Session[]): Session[] {
  const result = [...local]
  const indexById = new Map(result.map((s, i) => [s.id, i]))

  for (const r of remote) {
    if (r.status === 'active') continue
    const idx = indexById.get(r.id)
    if (idx === undefined) {
      indexById.set(r.id, result.length)
      result.push(r)
    } else {
      result[idx] = pickNewer(result[idx], r)
    }
  }
  return result
}

/** 合并全局设置:远端更新时,缩短冷静期进入待生效 */
export function mergeSettings(local: Settings, remote: Settings, now: number): Settings {
  if (pickNewer(local, remote) === local) return local
  const { pendingCooldown: _pending, ...remoteDraft } = remote
  const edited = planSettingsEdit(local, remoteDraft, now, { deviceId: remote.deviceId })
  return { ...edited, updatedAt: remote.updatedAt, deviceId: remote.deviceId }
}
