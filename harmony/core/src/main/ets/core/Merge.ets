import { GuardRule, GuardTarget, Session, Settings, SyncMeta } from './Types'

// 多来源数据合并与导出过滤(ArkTS 严格模式),规范见 docs/spec/merge.md。

export function pickNewer<T extends SyncMeta>(a: T, b: T): T {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? a : b
  return a.deviceId >= b.deviceId ? a : b
}

/** 设备本地目标:iOS / 鸿蒙的不透明 token,只在生成它的设备上有意义,不随导出和合并流转 */
function isDeviceLocalTarget(tg: GuardTarget): boolean {
  return tg.kind === 'ios' || tg.kind === 'harmony'
}

function cloneRuleWithTargets(r: GuardRule, targets: GuardTarget[]): GuardRule {
  return {
    id: r.id,
    name: r.name,
    targets,
    enabled: r.enabled,
    mode: r.mode,
    defaultDurationMin: r.defaultDurationMin,
    durationOptionsMin: r.durationOptionsMin.slice(),
    lockoutMin: r.lockoutMin,
    checkInIntervalMin: r.checkInIntervalMin,
    graceLeaveSec: r.graceLeaveSec,
    maxNotDoneCount: r.maxNotDoneCount,
    strictness: r.strictness,
    deviceId: r.deviceId,
    schemaVersion: r.schemaVersion,
    updatedAt: r.updatedAt,
    deleted: r.deleted,
  }
}

function nonDeviceLocalTargets(r: GuardRule): GuardTarget[] {
  const out: GuardTarget[] = []
  for (const tg of r.targets) {
    if (!isDeviceLocalTarget(tg)) out.push(tg)
  }
  return out
}

/** 丢弃规则里的设备本地目标;没有设备本地目标时原样返回 */
function withoutDeviceLocalTargets(r: GuardRule): GuardRule {
  const kept = nonDeviceLocalTargets(r)
  if (kept.length === r.targets.length) return r
  return cloneRuleWithTargets(r, kept)
}

/** 远端规则胜出:整条替换,但本地的设备本地目标接在后面保留(远端是墓碑则不保留) */
function adoptRemoteRule(local: GuardRule, remote: GuardRule): GuardRule {
  const targets: GuardTarget[] = nonDeviceLocalTargets(remote)
  if (!remote.deleted) {
    for (const tg of local.targets) {
      if (isDeviceLocalTarget(tg)) targets.push(tg)
    }
  }
  return cloneRuleWithTargets(remote, targets)
}

/**
 * 合并规则:按 id 对应,远端更新的整条替换本地,新增的追加在后面
 * 设备本地目标(ios / harmony)永远以本地为准:远端携带的丢弃,远端胜出整条替换时保留本地的
 */
export function mergeRules(local: GuardRule[], remote: GuardRule[]): GuardRule[] {
  const result: GuardRule[] = local.slice()
  const indexById: Map<string, number> = new Map()
  for (let i = 0; i < result.length; i++) {
    indexById.set(result[i].id, i)
  }
  for (const r of remote) {
    const idx = indexById.get(r.id)
    if (idx === undefined) {
      indexById.set(r.id, result.length)
      result.push(withoutDeviceLocalTargets(r))
    } else {
      const current = result[idx]
      if (pickNewer(current, r) !== current) {
        result[idx] = adoptRemoteRule(current, r)
      }
    }
  }
  return result
}

export function mergeSessions(local: Session[], remote: Session[]): Session[] {
  const result: Session[] = local.slice()
  const indexById: Map<string, number> = new Map()
  for (let i = 0; i < result.length; i++) {
    indexById.set(result[i].id, i)
  }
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

export function mergeSettings(local: Settings, remote: Settings): Settings {
  return pickNewer(local, remote)
}

/** 导出前过滤仅本设备的 ios / harmony token,不修改本地原规则 */
export function stripDeviceLocalTargets(rules: GuardRule[]): GuardRule[] {
  const out: GuardRule[] = []
  for (const r of rules) {
    out.push(cloneRuleWithTargets(r, nonDeviceLocalTargets(r)))
  }
  return out
}
