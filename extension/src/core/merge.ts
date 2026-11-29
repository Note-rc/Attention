import type { GuardRule, GuardTarget, Session, Settings, SyncMeta } from './types'

// 多来源数据合并(JSON 导入,以及以后的同步)。规范见 docs/spec/merge.md。

/** 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜;完全相同取 a */
export function pickNewer<T extends SyncMeta>(a: T, b: T): T {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? a : b
  return a.deviceId >= b.deviceId ? a : b
}

/** 设备本地目标:iOS / 鸿蒙的不透明 token,只在生成它的设备上有意义,不随导出和合并流转 */
function isDeviceLocalTarget(t: GuardTarget): boolean {
  return t.kind === 'ios' || t.kind === 'harmony'
}

/** 丢弃规则里的设备本地目标;没有设备本地目标时原样返回 */
function withoutDeviceLocalTargets(rule: GuardRule): GuardRule {
  if (!rule.targets.some(isDeviceLocalTarget)) return rule
  return { ...rule, targets: rule.targets.filter((t) => !isDeviceLocalTarget(t)) }
}

/** 远端规则胜出:整条替换,但本地的设备本地目标接在后面保留(远端是墓碑则不保留) */
function adoptRemoteRule(local: GuardRule, remote: GuardRule): GuardRule {
  const kept = remote.deleted ? [] : local.targets.filter(isDeviceLocalTarget)
  if (kept.length === 0) return withoutDeviceLocalTargets(remote)
  return { ...remote, targets: [...remote.targets.filter((t) => !isDeviceLocalTarget(t)), ...kept] }
}

/**
 * 合并规则:按 id 对应,远端更新的整条替换本地,否则保留本地;远端新增的追加在后面。
 * 结果保留胜出一方的 updatedAt 和 deviceId,避免同步时来回覆盖。
 * 设备本地目标(ios / harmony)永远以本地为准:远端携带的丢弃,远端胜出整条替换时保留本地的。
 */
export function mergeRules(local: GuardRule[], remote: GuardRule[]): GuardRule[] {
  const result = [...local]
  const indexById = new Map(result.map((r, i) => [r.id, i]))

  for (const r of remote) {
    const idx = indexById.get(r.id)
    if (idx === undefined) {
      indexById.set(r.id, result.length)
      result.push(withoutDeviceLocalTargets(r))
      continue
    }
    const current = result[idx]
    result[idx] = pickNewer(current, r) === current ? current : adoptRemoteRule(current, r)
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

/** 合并全局设置:取较新的一份 */
export function mergeSettings(local: Settings, remote: Settings): Settings {
  return pickNewer(local, remote)
}
