package app.focusgate.engine

import app.focusgate.core.SessionStatus
import app.focusgate.core.resolveRuleForPackage
import app.focusgate.data.AppState

/** 延迟检查启动结果时,用户可能已经切走、开始会话或停用了规则,不能再覆盖屏幕。 */
fun guardFallbackNeeded(state: AppState?, foreground: String?, ruleId: String, packageName: String): Boolean {
    if (state == null || foreground != packageName) return false
    if (resolveRuleForPackage(state.rules, packageName)?.id != ruleId) return false
    return state.runtime[ruleId]?.session?.status != SessionStatus.ACTIVE
}
