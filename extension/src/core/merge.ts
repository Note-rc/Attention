import type { GuardRule, Session, Settings, SyncMeta } from './types'

// 多来源数据合并(JSON 导入,以及以后的同步)。规范见 docs/spec/merge.md。

/** 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜;完全相同取 a */
export function pickNewer<T extends SyncMeta>(a: T, b: T): T {
  if (a.updatedAt !== b.updatedAt) return a.updatedAt > b.updatedAt ? a : b
  return a.deviceId >= b.deviceId ? a : b
}

/**
 * 合并规则:按 id 对应,远端更新的整条替换本地,否则保留本地;远端新增的追加在后面。
 * 结果保留胜出一方的 updatedAt 和 deviceId,避免同步时来回覆盖。
 */
export function mergeRules(local: GuardRule[], remote: GuardRule[]): GuardRule[] {
  const result = [...local]
  const indexById = new Map(result.map((r, i) => [r.id, i]))

  for (const r of remote) {
    const idx = indexById.get(r.id)
    if (idx === undefined) {
      indexById.set(r.id, result.length)
      result.push(r)
      continue
    }
    result[idx] = pickNewer(result[idx], r)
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
