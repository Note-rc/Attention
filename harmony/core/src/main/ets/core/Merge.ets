import { GuardRule, GuardTarget, Session, Settings, SyncMeta } from './Types'

// 多来源数据合并与导出过滤(ArkTS 严格模式),规范见 docs/spec/merge.md。

export function pickNewer<T extends SyncMeta>(a: T, b: T): T {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? a : b
  return a.deviceId >= b.deviceId ? a : b
}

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
      result.push(r)
    } else {
      result[idx] = pickNewer(result[idx], r)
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
    const kept: GuardTarget[] = []
    for (const tg of r.targets) {
      if (tg.kind !== 'ios' && tg.kind !== 'harmony') kept.push(tg)
    }
    out.push({
      id: r.id,
      name: r.name,
      targets: kept,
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
    })
  }
  return out
}
