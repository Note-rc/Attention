package app.focusgate.engine

import app.focusgate.core.GuardRule
import app.focusgate.core.RuleMode
import app.focusgate.core.SessionMode
import app.focusgate.core.SessionStatus
import app.focusgate.core.Settings
import app.focusgate.core.Strictness

/** 会话命令的结果 */
sealed interface CmdResult {
    /** suggestLeave: 本次回答是否触发了“建议离开” */
    data class Ok(val suggestLeave: Boolean = false) : CmdResult

    /**
     * error: 错误码(状态机拒绝原因,或 not_found / invalid_value / invalid_json 等)
     * detail: 错误细节
     */
    data class Fail(val error: String, val detail: String? = null) : CmdResult
}

val CmdResult.isOk: Boolean get() = this is CmdResult.Ok

/** 保存规则的结果 */
sealed interface SaveRuleResult {
    /** rule: 保存后的规则(放宽的改动在 pendingChange 里) */
    data class Ok(val rule: GuardRule) : SaveRuleResult
    data class Fail(val error: ValidationError, val detail: String? = null) : SaveRuleResult
}

/** 保存设置的结果 */
sealed interface SaveSettingsResult {
    data class Ok(val settings: Settings) : SaveSettingsResult
    data class Fail(val error: String) : SaveSettingsResult
}

/** 导入结果 */
sealed interface ImportResult {
    data class Ok(val rules: Int, val sessions: Int) : ImportResult
    data class Fail(val error: String) : ImportResult
}

/**
 * decision: 对此次打开的处理(none 规则不存在 / block 被锁定 / allow 已有会话放行 / gate 需要守门)
 * lockedUntil: block 时的锁定截止时间戳
 * info: gate 时守门页需要的信息
 */
sealed interface GateOpenResult {
    data object None : GateOpenResult
    data class Block(val lockedUntil: Long) : GateOpenResult
    data object Allow : GateOpenResult
    data class Gate(val info: GateInfo) : GateOpenResult
}

/**
 * ruleName: 规则名称
 * targetLabel: 被守门的应用名称
 * mode: 规则模式
 * durationOptionsMin: 时间控制可选时长
 * defaultDurationMin: 默认时长
 * checkInOptionsMin: 目标询问间隔可选档位
 * defaultCheckInMin: 默认询问间隔
 * goalMinLength: 目标文本最短长度
 * todayCount: 今天已打开次数
 * todayMinutes: 今天已使用分钟数
 */
data class GateInfo(
    val ruleName: String,
    val targetLabel: String,
    val mode: RuleMode,
    val durationOptionsMin: List<Int>,
    val defaultDurationMin: Int,
    val checkInOptionsMin: List<Int>,
    val defaultCheckInMin: Int,
    val goalMinLength: Int,
    val todayCount: Int,
    val todayMinutes: Int,
)

/**
 * mode: 上一次会话的模式
 * goalText: 上一次的目标
 * status: 上一次会话的结果
 * startedAt: 开始时间戳
 * endedAt: 结束时间戳
 */
data class LastSession(
    val mode: SessionMode,
    val goalText: String?,
    val status: SessionStatus,
    val startedAt: Long,
    val endedAt: Long?,
)

/**
 * ruleName: 规则名称
 * lockedUntil: 锁定截止时间戳,没有锁定则为空
 * strictness: 绕过强度
 * emergencyLeft: 今天还剩几次紧急解锁
 * last: 该规则上一次会话
 */
data class BlockedInfo(
    val ruleName: String,
    val lockedUntil: Long?,
    val strictness: Strictness,
    val emergencyLeft: Int,
    val last: LastSession?,
)
