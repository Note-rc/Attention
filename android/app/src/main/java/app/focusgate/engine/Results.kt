package app.focusgate.engine

import app.focusgate.core.GuardRule
import app.focusgate.core.Settings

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
    /** rule: 保存后的规则 */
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
 * decision: 对此次打开的处理(none 规则不存在 / allow 已有会话放行 / gate 需要守门)
 * info: gate 时守门页需要的信息
 */
sealed interface GateOpenResult {
    data object None : GateOpenResult
    data object Allow : GateOpenResult
    data class Gate(val info: GateInfo) : GateOpenResult
}

/**
 * ruleName: 规则名称
 * targetLabel: 被守门的应用名称
 * checkInOptionsMin: 目标询问间隔可选档位
 * defaultCheckInMin: 默认询问间隔
 * goalMinLength: 目标文本最短长度
 * todayCount: 今天已打开次数
 * todayMinutes: 今天已使用分钟数
 */
data class GateInfo(
    val ruleName: String,
    val targetLabel: String,
    val checkInOptionsMin: List<Int>,
    val defaultCheckInMin: Int,
    val goalMinLength: Int,
    val todayCount: Int,
    val todayMinutes: Int,
)
