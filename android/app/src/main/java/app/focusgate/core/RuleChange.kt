package app.focusgate.core

// 规则修改:收紧立即生效,放宽走冷静期。规范见 docs/spec/rule-change.md,行为与 Chrome 端 ruleChange.ts 一致。

/** 一个字段改动的方向 */
private enum class Direction { SAME, TIGHTEN, LOOSEN, NEUTRAL }

private fun modeRank(mode: RuleMode): Int = when (mode) {
    RuleMode.TIME -> 0
    RuleMode.GOAL -> 1
    RuleMode.ASK -> 1
}

private fun strictnessRank(strictness: Strictness): Int = when (strictness) {
    Strictness.NONE -> 0
    Strictness.FRICTION -> 1
    Strictness.RELAXED -> 2
}

private fun byNumber(cur: Int, next: Int, biggerIsLoosen: Boolean): Direction {
    if (cur == next) return Direction.SAME
    val bigger = next > cur
    return if (bigger == biggerIsLoosen) Direction.LOOSEN else Direction.TIGHTEN
}

private fun byRank(curRank: Int, nextRank: Int): Direction {
    if (curRank == nextRank) return Direction.NEUTRAL
    return if (nextRank > curRank) Direction.LOOSEN else Direction.TIGHTEN
}

private fun <T> byEquality(cur: T, next: T): Direction = if (cur == next) Direction.SAME else Direction.NEUTRAL

private fun classifyDurationOptions(cur: List<Int>, next: List<Int>): Direction {
    if (cur.sorted() == next.sorted()) return Direction.SAME
    val mc = cur.maxOrNull() ?: 0
    val mn = next.maxOrNull() ?: 0
    if (mc == mn) return Direction.NEUTRAL
    return if (mn > mc) Direction.LOOSEN else Direction.TIGHTEN
}

/** 把补丁里出现的字段覆盖到规则上 */
private fun GuardRule.withPatch(patch: RulePatch): GuardRule = copy(
    name = patch.name ?: name,
    targets = patch.targets ?: targets,
    enabled = patch.enabled ?: enabled,
    mode = patch.mode ?: mode,
    defaultDurationMin = patch.defaultDurationMin ?: defaultDurationMin,
    durationOptionsMin = patch.durationOptionsMin ?: durationOptionsMin,
    lockoutMin = patch.lockoutMin ?: lockoutMin,
    checkInIntervalMin = patch.checkInIntervalMin ?: checkInIntervalMin,
    graceLeaveSec = patch.graceLeaveSec ?: graceLeaveSec,
    maxNotDoneCount = patch.maxNotDoneCount ?: maxNotDoneCount,
    strictness = patch.strictness ?: strictness,
    deleted = patch.deleted ?: deleted,
)

/**
 * deviceId: 当前设备标识
 * cooldownMin: 放宽规则的冷静期(分钟)
 */
data class RuleEditContext(
    val deviceId: String,
    val cooldownMin: Int,
)

/** 计算一次规则编辑的结果:收紧和中性的立即生效,放宽的进入 pendingChange */
fun planRuleEdit(current: GuardRule?, draft: GuardRule, now: Long, ctx: RuleEditContext): GuardRule {
    if (current == null) {
        return draft.copy(pendingChange = null, updatedAt = now, deviceId = ctx.deviceId)
    }

    var immediate: GuardRule = current
    var patch = RulePatch()

    // 标量字段:同值跳过,放宽进补丁,其余立即生效
    fun apply(dir: Direction, intoPatch: (RulePatch) -> RulePatch, intoRule: (GuardRule) -> GuardRule) {
        when (dir) {
            Direction.SAME -> Unit
            Direction.LOOSEN -> patch = intoPatch(patch)
            else -> immediate = intoRule(immediate)
        }
    }

    apply(byEquality(current.name, draft.name), { it.copy(name = draft.name) }, { it.copy(name = draft.name) })
    apply(
        byEquality(current.defaultDurationMin, draft.defaultDurationMin),
        { it.copy(defaultDurationMin = draft.defaultDurationMin) },
        { it.copy(defaultDurationMin = draft.defaultDurationMin) },
    )
    apply(
        if (current.enabled == draft.enabled) Direction.SAME else if (current.enabled) Direction.LOOSEN else Direction.TIGHTEN,
        { it.copy(enabled = draft.enabled) },
        { it.copy(enabled = draft.enabled) },
    )
    apply(
        if (current.deleted == draft.deleted) Direction.SAME else if (current.deleted) Direction.TIGHTEN else Direction.LOOSEN,
        { it.copy(deleted = draft.deleted) },
        { it.copy(deleted = draft.deleted) },
    )
    apply(
        if (current.mode == draft.mode) Direction.SAME else byRank(modeRank(current.mode), modeRank(draft.mode)),
        { it.copy(mode = draft.mode) },
        { it.copy(mode = draft.mode) },
    )
    apply(
        classifyDurationOptions(current.durationOptionsMin, draft.durationOptionsMin),
        { it.copy(durationOptionsMin = draft.durationOptionsMin) },
        { it.copy(durationOptionsMin = draft.durationOptionsMin) },
    )
    apply(
        byNumber(current.lockoutMin, draft.lockoutMin, biggerIsLoosen = false),
        { it.copy(lockoutMin = draft.lockoutMin) },
        { it.copy(lockoutMin = draft.lockoutMin) },
    )
    apply(
        byNumber(current.checkInIntervalMin, draft.checkInIntervalMin, biggerIsLoosen = true),
        { it.copy(checkInIntervalMin = draft.checkInIntervalMin) },
        { it.copy(checkInIntervalMin = draft.checkInIntervalMin) },
    )
    apply(
        byNumber(current.graceLeaveSec, draft.graceLeaveSec, biggerIsLoosen = true),
        { it.copy(graceLeaveSec = draft.graceLeaveSec) },
        { it.copy(graceLeaveSec = draft.graceLeaveSec) },
    )
    apply(
        byNumber(current.maxNotDoneCount, draft.maxNotDoneCount, biggerIsLoosen = true),
        { it.copy(maxNotDoneCount = draft.maxNotDoneCount) },
        { it.copy(maxNotDoneCount = draft.maxNotDoneCount) },
    )
    apply(
        if (current.strictness == draft.strictness) {
            Direction.SAME
        } else {
            byRank(strictnessRank(current.strictness), strictnessRank(draft.strictness))
        },
        { it.copy(strictness = draft.strictness) },
        { it.copy(strictness = draft.strictness) },
    )

    // 目标列表:添加立即生效,删除进入待生效补丁
    val curKeys = current.targets.map(::targetKey).toSet()
    val draftKeys = draft.targets.map(::targetKey).toSet()
    val added = draft.targets.filter { targetKey(it) !in curKeys }
    val removed = current.targets.filter { targetKey(it) !in draftKeys }
    immediate = immediate.copy(targets = current.targets + added)
    if (removed.isNotEmpty()) patch = patch.copy(targets = draft.targets)

    var pending: PendingChange? = null
    if (!patch.isEmpty()) {
        if (ctx.cooldownMin == 0) {
            immediate = immediate.withPatch(patch)
        } else {
            val existing = current.pendingChange
            val effectiveAt = if (existing != null && existing.patch == patch) {
                existing.effectiveAt
            } else {
                now + ctx.cooldownMin * MINUTE_MS
            }
            pending = PendingChange(patch, effectiveAt)
        }
    }

    immediate = immediate.copy(pendingChange = pending)

    // 没有任何实际变化时原样返回,避免无意义地刷新 updatedAt
    if (immediate == current) return current
    return immediate.copy(updatedAt = now, deviceId = ctx.deviceId)
}

/** 应用已到生效时间的待生效改动 */
fun applyDuePending(rule: GuardRule, now: Long): GuardRule {
    val pending = rule.pendingChange ?: return rule
    if (pending.effectiveAt > now) return rule
    return rule.copy(pendingChange = null).withPatch(pending.patch).copy(updatedAt = now)
}

/** 界面编辑用的视图:把待生效补丁叠加到规则上(保留 pendingChange 字段) */
fun effectiveView(rule: GuardRule): GuardRule {
    val pending = rule.pendingChange ?: return rule
    return rule.withPatch(pending.patch)
}

/** deviceId: 当前设备标识 */
data class SettingsEditContext(val deviceId: String)

/** 计算一次设置编辑的结果:缩短冷静期属于放宽,要用旧冷静期等待 */
fun planSettingsEdit(current: Settings, draft: Settings, now: Long, ctx: SettingsEditContext): Settings {
    var next = current.copy(pendingCooldown = null, notificationsEnabled = draft.notificationsEnabled)

    if (draft.cooldownMin < current.cooldownMin) {
        if (current.cooldownMin == 0) {
            next = next.copy(cooldownMin = draft.cooldownMin)
        } else {
            val existing = current.pendingCooldown
            next = next.copy(
                cooldownMin = current.cooldownMin,
                pendingCooldown = PendingCooldown(
                    value = draft.cooldownMin,
                    effectiveAt = if (existing != null && existing.value == draft.cooldownMin) {
                        existing.effectiveAt
                    } else {
                        now + current.cooldownMin * MINUTE_MS
                    },
                ),
            )
        }
    } else {
        next = next.copy(cooldownMin = draft.cooldownMin)
    }

    if (next == current) return current
    return next.copy(updatedAt = now, deviceId = ctx.deviceId)
}

/** 应用已到生效时间的冷静期缩短 */
fun applyDueSettings(settings: Settings, now: Long): Settings {
    val pending = settings.pendingCooldown ?: return settings
    if (pending.effectiveAt > now) return settings
    return settings.copy(pendingCooldown = null, cooldownMin = pending.value, updatedAt = now)
}
