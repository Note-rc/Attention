package app.focusgate.ui

import app.focusgate.core.GuardRule
import app.focusgate.core.RuleMode
import app.focusgate.core.RulePatch
import app.focusgate.core.SessionStatus
import app.focusgate.core.Strictness
import app.focusgate.engine.CmdResult
import app.focusgate.engine.ValidationError
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

// 界面文案与格式化,与 Chrome 端 ui/format.ts、describe.ts、errors.ts 保持同样的措辞。

private fun pad(n: Long): String = n.toString().padStart(2, '0')

/** 毫秒转 mm:ss 或 h:mm:ss,不足 0 按 0 处理,向上取整到秒 */
fun formatCountdown(ms: Long): String {
    val total = maxOf(0L, (ms + 999) / 1000)
    val h = total / 3600
    val m = (total % 3600) / 60
    val s = total % 60
    return if (h > 0) "$h:${pad(m)}:${pad(s)}" else "${pad(m)}:${pad(s)}"
}

/** 分钟数转中文,如 90 -> 1 小时 30 分钟 */
fun formatMinutes(min: Int): String {
    if (min < 60) return "$min 分钟"
    val h = min / 60
    val m = min % 60
    return if (m == 0) "$h 小时" else "$h 小时 $m 分钟"
}

/** 秒数转中文 */
fun formatSeconds(sec: Int): String = if (sec < 60) "$sec 秒" else formatMinutes(Math.round(sec / 60.0).toInt())

private val CLOCK = DateTimeFormatter.ofPattern("HH:mm")
private val DATE_TIME = DateTimeFormatter.ofPattern("MM-dd HH:mm")

/** 时间戳转 HH:mm */
fun formatClock(ts: Long, zone: ZoneId = ZoneId.systemDefault()): String = CLOCK.format(Instant.ofEpochMilli(ts).atZone(zone))

/** 时间戳转 MM-DD HH:mm */
fun formatDateTime(ts: Long, zone: ZoneId = ZoneId.systemDefault()): String = DATE_TIME.format(Instant.ofEpochMilli(ts).atZone(zone))

fun statusLabel(status: SessionStatus): String = when (status) {
    SessionStatus.ACTIVE -> "进行中"
    SessionStatus.COMPLETED -> "已完成"
    SessionStatus.EXPIRED -> "时间到"
    SessionStatus.ABANDONED -> "已放弃"
}

fun modeLabel(mode: RuleMode): String = when (mode) {
    RuleMode.TIME -> "时间控制"
    RuleMode.GOAL -> "计划目标"
    RuleMode.ASK -> "每次询问"
}

fun strictnessLabel(strictness: Strictness): String = when (strictness) {
    Strictness.NONE -> "不可绕过"
    Strictness.FRICTION -> "摩擦解锁"
    Strictness.RELAXED -> "宽松"
}

fun strictnessHint(strictness: Strictness): String = when (strictness) {
    Strictness.NONE -> "锁定期内无法解锁"
    Strictness.FRICTION -> "每天 1 次,需要等待并二次确认"
    Strictness.RELAXED -> "每天 3 次,点一下即可"
}

/** 规则的一行摘要 */
fun ruleSummary(rule: GuardRule): String {
    val parts = mutableListOf<String>()
    if (rule.mode != RuleMode.GOAL) {
        parts += "时长 " + rule.durationOptionsMin.joinToString(" / ") { formatMinutes(it) }
        parts += if (rule.lockoutMin > 0) "超时锁定 ${formatMinutes(rule.lockoutMin)}" else "超时仅拦截当次"
    }
    if (rule.mode != RuleMode.TIME) {
        parts += "询问间隔不超过 ${formatMinutes(rule.checkInIntervalMin)}"
        parts += "连续 ${rule.maxNotDoneCount} 次“还没”升级提醒"
    }
    parts += strictnessLabel(rule.strictness)
    return parts.joinToString(" · ")
}

/** 把待生效的补丁翻译成人话 */
fun describePatch(patch: RulePatch): List<String> {
    val out = mutableListOf<String>()
    if (patch.deleted == true) out += "删除这条规则"
    if (patch.enabled == false) out += "停用这条规则"
    patch.mode?.let { out += "模式改为${modeLabel(it)}" }
    patch.durationOptionsMin?.let { opts -> out += "时长档位改为 " + opts.joinToString(" / ") { formatMinutes(it) } }
    patch.lockoutMin?.let { out += if (it > 0) "锁定时长改为 ${formatMinutes(it)}" else "取消超时锁定" }
    patch.checkInIntervalMin?.let { out += "询问间隔上限改为 ${formatMinutes(it)}" }
    patch.graceLeaveSec?.let { out += "离开宽限改为 ${formatSeconds(it)}" }
    patch.maxNotDoneCount?.let { out += "升级提醒改为连续 $it 次“还没”" }
    patch.strictness?.let { out += "绕过强度改为${strictnessLabel(it)}" }
    if (patch.targets != null) out += "移除部分应用"
    return out
}

private val ERROR_TEXT = mapOf(
    "locked" to "当前处于锁定期,暂时不能开始",
    "session_active" to "已经有进行中的会话",
    "mode_not_allowed" to "这条规则不支持这种模式",
    "invalid_duration" to "时长不在允许的档位里",
    "goal_too_short" to "目标写得太简单了,再具体一点",
    "invalid_interval" to "询问间隔不在允许的档位里",
    "no_prompt" to "现在没有待回答的询问",
    "no_goal_session" to "没有进行中的目标",
    "emergency_not_allowed" to "这条规则不允许紧急解锁",
    "not_locked" to "当前没有处于锁定期",
    "emergency_limit" to "今天的紧急解锁次数已经用完",
    "not_found" to "规则不存在,可能已被删除或停用",
    "invalid_json" to "数据格式不正确",
    "invalid_value" to "数值不合法",
    "name_empty" to "请填写规则名称",
    "name_too_long" to "规则名称最多 30 个字",
    "duration_options_invalid" to "至少选一个时长档位(1 到 1440 分钟)",
    "lockout_invalid" to "锁定时长需要在 0 到 1440 分钟之间",
    "interval_invalid" to "询问间隔需要在 1 到 120 分钟之间",
    "grace_invalid" to "离开宽限需要在 0 到 3600 秒之间",
    "max_not_done_invalid" to "升级提醒次数需要在 1 到 20 之间",
    "target_duplicate" to "应用重复了",
    "target_conflict" to "这个应用已经在别的规则里",
)

/** 把错误码转成用户能看懂的提示 */
fun errorText(code: String, detail: String? = null): String {
    val base = ERROR_TEXT[code] ?: "操作失败($code)"
    return if (detail != null && code == "target_conflict") "$base:$detail" else base
}

fun errorText(failure: CmdResult.Fail): String = errorText(failure.error, failure.detail)

fun errorText(error: ValidationError, detail: String? = null): String = errorText(error.code, detail)
