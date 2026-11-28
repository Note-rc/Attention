package app.focusgate.core

// 多来源数据合并(JSON 导入,以及以后的同步)。规范见 docs/spec/merge.md,行为与 Chrome 端 merge.ts 一致。

/** 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜;完全相同取 a */
fun <T : SyncMeta> pickNewer(a: T, b: T): T {
    if (a.updatedAt != b.updatedAt) return if (a.updatedAt > b.updatedAt) a else b
    return if (a.deviceId >= b.deviceId) a else b
}

/**
 * 合并规则。远端更新的规则被当成一次编辑:放宽进入本机冷静期,收紧立即生效。
 * 结果保留远端的 updatedAt 和 deviceId,避免同步时来回覆盖。
 */
fun mergeRules(local: List<GuardRule>, remote: List<GuardRule>, now: Long, ctx: RuleEditContext): List<GuardRule> {
    val result = local.toMutableList()
    val indexById = HashMap<String, Int>()
    result.forEachIndexed { i, r -> indexById[r.id] = i }

    for (r in remote) {
        val idx = indexById[r.id]
        if (idx == null) {
            indexById[r.id] = result.size
            result += r.copy(pendingChange = null)
            continue
        }
        val l = result[idx]
        if (pickNewer(l, r) === l) continue
        val edited = planRuleEdit(l, r.copy(pendingChange = null), now, ctx)
        result[idx] = edited.copy(updatedAt = r.updatedAt, deviceId = r.deviceId)
    }
    return result
}

/** 合并已结束的会话:按 id 取并集,同 id 取较新者,远端进行中的会话忽略 */
fun mergeSessions(local: List<Session>, remote: List<Session>): List<Session> {
    val result = local.toMutableList()
    val indexById = HashMap<String, Int>()
    result.forEachIndexed { i, s -> indexById[s.id] = i }

    for (r in remote) {
        if (r.status == SessionStatus.ACTIVE) continue
        val idx = indexById[r.id]
        if (idx == null) {
            indexById[r.id] = result.size
            result += r
        } else {
            result[idx] = pickNewer(result[idx], r)
        }
    }
    return result
}

/** 合并全局设置:远端更新时,缩短冷静期进入待生效 */
fun mergeSettings(local: Settings, remote: Settings, now: Long): Settings {
    if (pickNewer(local, remote) === local) return local
    val edited = planSettingsEdit(local, remote.copy(pendingCooldown = null), now, SettingsEditContext(remote.deviceId))
    return edited.copy(updatedAt = remote.updatedAt, deviceId = remote.deviceId)
}
