package app.focusgate.core

// 多来源数据合并(JSON 导入,以及以后的同步)。规范见 docs/spec/merge.md,行为与 Chrome 端 merge.ts 一致。

/** 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜;完全相同取 a */
fun <T : SyncMeta> pickNewer(a: T, b: T): T {
    if (a.updatedAt != b.updatedAt) return if (a.updatedAt > b.updatedAt) a else b
    return if (a.deviceId >= b.deviceId) a else b
}

/** 设备本地目标:iOS / 鸿蒙的不透明 token,只在生成它的设备上有意义,不随导出和合并流转 */
private fun GuardTarget.isDeviceLocal(): Boolean = kind == TargetKind.IOS || kind == TargetKind.HARMONY

/** 丢弃规则里的设备本地目标;没有设备本地目标时原样返回 */
private fun withoutDeviceLocalTargets(rule: GuardRule): GuardRule =
    if (rule.targets.none { it.isDeviceLocal() }) rule else rule.copy(targets = rule.targets.filterNot { it.isDeviceLocal() })

/** 远端规则胜出:整条替换,但本地的设备本地目标接在后面保留(远端是墓碑则不保留) */
private fun adoptRemoteRule(local: GuardRule, remote: GuardRule): GuardRule {
    val kept = if (remote.deleted) emptyList() else local.targets.filter { it.isDeviceLocal() }
    if (kept.isEmpty()) return withoutDeviceLocalTargets(remote)
    return remote.copy(targets = remote.targets.filterNot { it.isDeviceLocal() } + kept)
}

/**
 * 合并规则:按 id 对应,远端更新的整条替换本地,否则保留本地;远端新增的追加在后面。
 * 结果保留胜出一方的 updatedAt 和 deviceId,避免同步时来回覆盖。
 * 设备本地目标(ios / harmony)永远以本地为准:远端携带的丢弃,远端胜出整条替换时保留本地的。
 */
fun mergeRules(local: List<GuardRule>, remote: List<GuardRule>): List<GuardRule> {
    val result = local.toMutableList()
    val indexById = HashMap<String, Int>()
    result.forEachIndexed { i, r -> indexById[r.id] = i }

    for (r in remote) {
        val idx = indexById[r.id]
        if (idx == null) {
            indexById[r.id] = result.size
            result += withoutDeviceLocalTargets(r)
            continue
        }
        val current = result[idx]
        result[idx] = if (pickNewer(current, r) === current) current else adoptRemoteRule(current, r)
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

/** 合并全局设置:取较新的一份 */
fun mergeSettings(local: Settings, remote: Settings): Settings = pickNewer(local, remote)
