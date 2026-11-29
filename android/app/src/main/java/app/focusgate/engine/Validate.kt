package app.focusgate.engine

import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.TargetKind
import app.focusgate.core.findTargetOwner

/** 规则草稿校验错误,错误码与 Chrome 端一致 */
enum class ValidationError(val code: String) {
    NAME_EMPTY("name_empty"),
    NAME_TOO_LONG("name_too_long"),
    DURATION_OPTIONS_INVALID("duration_options_invalid"),
    LOCKOUT_INVALID("lockout_invalid"),
    INTERVAL_INVALID("interval_invalid"),
    GRACE_INVALID("grace_invalid"),
    MAX_NOT_DONE_INVALID("max_not_done_invalid"),
    TARGET_DUPLICATE("target_duplicate"),
    TARGET_CONFLICT("target_conflict"),
}

/**
 * rule: 规范化后的规则
 * error: 错误码
 * detail: 错误细节(冲突时为占用该目标的规则名称)
 */
sealed interface ValidateResult {
    data class Ok(val rule: GuardRule) : ValidateResult
    data class Fail(val error: ValidationError, val detail: String? = null) : ValidateResult
}

/**
 * 校验并规范化规则草稿:档位去重排序,默认时长落在档位内,应用目标检查重复和冲突。
 * 网站目标在 Android 端不参与匹配,原样保留。
 */
fun validateRuleDraft(draft: GuardRule, allRules: List<GuardRule>): ValidateResult {
    val name = draft.name.trim()
    if (name.isEmpty()) return ValidateResult.Fail(ValidationError.NAME_EMPTY)
    if (name.codePointCount(0, name.length) > 30) return ValidateResult.Fail(ValidationError.NAME_TOO_LONG)

    val options = draft.durationOptionsMin.distinct().sorted()
    if (options.isEmpty() || !options.all { it in 1..1440 }) return ValidateResult.Fail(ValidationError.DURATION_OPTIONS_INVALID)
    if (draft.lockoutMin !in 0..1440) return ValidateResult.Fail(ValidationError.LOCKOUT_INVALID)
    if (draft.checkInIntervalMin !in 1..120) return ValidateResult.Fail(ValidationError.INTERVAL_INVALID)
    if (draft.graceLeaveSec !in 0..3600) return ValidateResult.Fail(ValidationError.GRACE_INVALID)
    if (draft.maxNotDoneCount !in 1..20) return ValidateResult.Fail(ValidationError.MAX_NOT_DONE_INVALID)

    val targets = mutableListOf<GuardTarget>()
    val seen = HashSet<String>()
    for (t in draft.targets) {
        if (t.kind != TargetKind.ANDROID) {
            targets += t
            continue
        }
        if (!seen.add(t.value)) return ValidateResult.Fail(ValidationError.TARGET_DUPLICATE, t.value)
        val owner = findTargetOwner(allRules, t, draft.id)
        if (owner != null) return ValidateResult.Fail(ValidationError.TARGET_CONFLICT, owner.name)
        targets += t.copy(label = t.label ?: t.value)
    }

    val defaultDuration = if (draft.defaultDurationMin in options) {
        draft.defaultDurationMin
    } else {
        options.filter { it <= draft.defaultDurationMin }.lastOrNull() ?: options.first()
    }

    return ValidateResult.Ok(draft.copy(name = name, targets = targets, durationOptionsMin = options, defaultDurationMin = defaultDuration))
}

/**
 * 校验跨设备导入的整份载荷(规范见 docs/spec/merge.md):
 * 校验必填字段与数值范围,不做跨规则 target_conflict 拒绝,原样保留非本端目标。
 */
fun isValidImportPayload(data: app.focusgate.data.ExportPayload): Boolean {
    if (data.version != 1) return false
    for (r in data.rules) {
        if (r.id.isBlank()) return false
        if (!r.deleted) {
            val trimmed = r.name.trim()
            if (trimmed.isEmpty() || trimmed.codePointCount(0, trimmed.length) > 30) return false
        }
        if (r.durationOptionsMin.isEmpty() || !r.durationOptionsMin.all { it in 1..1440 }) return false
        if (r.defaultDurationMin !in 1..1440) return false
        if (r.lockoutMin !in 0..1440) return false
        if (r.checkInIntervalMin !in 1..120) return false
        if (r.graceLeaveSec !in 0..3600) return false
        if (r.maxNotDoneCount !in 1..20) return false
        if (r.targets.any { it.value.isBlank() }) return false
    }
    for (s in data.sessions) {
        if (s.id.isBlank() || s.ruleId.isBlank()) return false
    }
    return true
}
