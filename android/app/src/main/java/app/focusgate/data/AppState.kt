package app.focusgate.data

import app.focusgate.core.GuardRule
import app.focusgate.core.RuleRuntime
import app.focusgate.core.Session
import app.focusgate.core.Settings
import kotlinx.serialization.Serializable

/**
 * rules: 全部规则(含已删除的墓碑)
 * runtime: 各规则的运行态,以规则 ID 为键
 * sessions: 已结束的历史会话
 * settings: 全局设置
 * deviceId: 当前设备标识
 */
@Serializable
data class AppState(
    val rules: List<GuardRule> = emptyList(),
    val runtime: Map<String, RuleRuntime> = emptyMap(),
    val sessions: List<Session> = emptyList(),
    val settings: Settings,
    val deviceId: String,
)

/**
 * version: 导出格式版本,与 Chrome 端相同(当前为 1)
 * exportedAt: 导出时间戳
 * rules: 规则(不含待生效改动)
 * sessions: 历史会话
 * settings: 全局设置(不含待生效的冷静期缩短)
 */
@Serializable
data class ExportPayload(
    val version: Int = 0,
    val exportedAt: Long = 0,
    val rules: List<GuardRule> = emptyList(),
    val sessions: List<Session> = emptyList(),
    val settings: Settings? = null,
)
