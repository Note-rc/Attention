package app.focusgate.ui

import androidx.annotation.StringRes
import app.focusgate.R
import app.focusgate.Str
import app.focusgate.core.GuardRule
import app.focusgate.core.RuleMode
import app.focusgate.core.SessionStatus
import app.focusgate.core.Strictness
import app.focusgate.engine.CmdResult
import app.focusgate.engine.ValidationError
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// 界面文案与格式化,措辞与 Chrome 端 ui/format.ts、describe.ts、errors.ts 保持一致。
// 文案都在字符串资源里(res/values 英文,res/values-zh 中文),这里只负责拼装。

private fun pad(n: Long): String = n.toString().padStart(2, '0')

/** 毫秒转 mm:ss 或 h:mm:ss,不足 0 按 0 处理,向上取整到秒 */
fun formatCountdown(ms: Long): String {
    val total = maxOf(0L, (ms + 999) / 1000)
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) "$h:${pad(m)}:${pad(s)}" else "${pad(m)}:${pad(s)}"
}

/** 分钟数转文字,如 90 -> 1 小时 30 分钟 / 1 h 30 min */
fun formatMinutes(min: Int): String {
    if (min < 60) return Str.get(R.string.fmt_minutes, min)
    val h = min / 60
    val m = min % 60
    return if (m == 0) Str.get(R.string.fmt_hours, h) else Str.get(R.string.fmt_hours_minutes, h, m)
}

/** 秒数转文字 */
fun formatSeconds(sec: Int): String =
    if (sec < 60) Str.get(R.string.fmt_seconds, sec) else formatMinutes(Math.round(sec / 60.0).toInt())

private val CLOCK = DateTimeFormatter.ofPattern("HH:mm")
private val DATE_TIME = DateTimeFormatter.ofPattern("MM-dd HH:mm")

/** 时间戳转 HH:mm */
fun formatClock(ts: Long, zone: ZoneId = ZoneId.systemDefault()): String = CLOCK.format(Instant.ofEpochMilli(ts).atZone(zone))

/** 时间戳转 MM-DD HH:mm */
fun formatDateTime(ts: Long, zone: ZoneId = ZoneId.systemDefault()): String = DATE_TIME.format(Instant.ofEpochMilli(ts).atZone(zone))

fun statusLabel(status: SessionStatus): String = Str.get(
    when (status) {
        SessionStatus.ACTIVE -> R.string.status_active
        SessionStatus.ENDED -> R.string.status_ended
        SessionStatus.EXPIRED -> R.string.status_expired
    },
)

fun modeLabel(mode: RuleMode): String = Str.get(
    when (mode) {
        RuleMode.TIME -> R.string.mode_time
        RuleMode.GOAL -> R.string.mode_goal
        RuleMode.ASK -> R.string.mode_ask
    },
)

fun strictnessLabel(strictness: Strictness): String = Str.get(
    when (strictness) {
        Strictness.NONE -> R.string.strict_none
        Strictness.FRICTION -> R.string.strict_friction
        Strictness.RELAXED -> R.string.strict_relaxed
    },
)

fun strictnessHint(strictness: Strictness): String = Str.get(
    when (strictness) {
        Strictness.NONE -> R.string.strict_hint_none
        Strictness.FRICTION -> R.string.strict_hint_friction
        Strictness.RELAXED -> R.string.strict_hint_relaxed
    },
)

/** 规则的一行摘要 */
fun ruleSummary(rule: GuardRule): String {
    val parts = mutableListOf<String>()
    if (rule.mode != RuleMode.GOAL) {
        parts += Str.get(R.string.summary_durations, rule.durationOptionsMin.joinToString(" / ") { formatMinutes(it) })
        parts += if (rule.lockoutMin > 0) {
            Str.get(R.string.summary_lockout, formatMinutes(rule.lockoutMin))
        } else {
            Str.get(R.string.summary_no_lockout)
        }
    }
    if (rule.mode != RuleMode.TIME) {
        parts += Str.get(R.string.summary_interval, formatMinutes(rule.checkInIntervalMin))
        parts += Str.get(R.string.summary_escalate, rule.maxNotDoneCount)
    }
    parts += strictnessLabel(rule.strictness)
    return parts.joinToString(" · ")
}

/** 错误码对应的文案,码与 Chrome 端一致 */
@StringRes
private fun errorRes(code: String): Int? = when (code) {
    "locked" -> R.string.err_locked
    "session_active" -> R.string.err_session_active
    "mode_not_allowed" -> R.string.err_mode_not_allowed
    "invalid_duration" -> R.string.err_invalid_duration
    "goal_too_short" -> R.string.err_goal_too_short
    "invalid_interval" -> R.string.err_invalid_interval
    "no_prompt" -> R.string.err_no_prompt
    "no_goal_session" -> R.string.err_no_goal_session
    "emergency_not_allowed" -> R.string.err_emergency_not_allowed
    "not_locked" -> R.string.err_not_locked
    "emergency_limit" -> R.string.err_emergency_limit
    "not_found" -> R.string.err_not_found
    "invalid_json" -> R.string.err_invalid_json
    "invalid_value" -> R.string.err_invalid_value
    "name_empty" -> R.string.err_name_empty
    "name_too_long" -> R.string.err_name_too_long
    "duration_options_invalid" -> R.string.err_duration_options_invalid
    "lockout_invalid" -> R.string.err_lockout_invalid
    "interval_invalid" -> R.string.err_interval_invalid
    "grace_invalid" -> R.string.err_grace_invalid
    "max_not_done_invalid" -> R.string.err_max_not_done_invalid
    "target_duplicate" -> R.string.err_target_duplicate
    "target_conflict" -> R.string.err_target_conflict
    else -> null
}

/** 把错误码转成用户能看懂的提示 */
fun errorText(code: String, detail: String? = null): String {
    val res = errorRes(code) ?: return Str.get(R.string.err_unknown, code)
    val base = Str.get(res)
    return if (detail != null && code == "target_conflict") "$base: $detail" else base
}

fun errorText(failure: CmdResult.Fail): String = errorText(failure.error, failure.detail)

fun errorText(error: ValidationError, detail: String? = null): String = errorText(error.code, detail)
