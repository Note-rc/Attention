package app.focusgate

import app.focusgate.core.GuardTarget
import app.focusgate.core.RuleRuntime
import app.focusgate.core.Session
import app.focusgate.core.SessionMode
import app.focusgate.core.TargetKind
import app.focusgate.core.createDefaultRule
import app.focusgate.core.createDefaultSettings
import app.focusgate.data.AppState
import app.focusgate.engine.guardFallbackNeeded
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class GuardFallbackTest {
    private val pkg = "com.xingin.xhs"
    private val rule = createDefaultRule("r1", "dev", 0).copy(
        targets = listOf(GuardTarget(TargetKind.ANDROID, pkg)),
    )
    private val state = AppState(rules = listOf(rule), settings = createDefaultSettings("dev", 0), deviceId = "dev")

    @Test
    fun 没有会话或已到期时需要兜底() {
        assertTrue(guardFallbackNeeded(state, pkg, rule.id, pkg))
        val locked = state.copy(runtime = mapOf(rule.id to RuleRuntime(rule.id, lockedUntil = 60_000)))
        assertTrue(guardFallbackNeeded(locked, pkg, rule.id, pkg))
    }

    @Test
    fun 切走锁屏停用删除或目标归属改变时撤销兜底() {
        assertFalse(guardFallbackNeeded(state, "launcher", rule.id, pkg))
        assertFalse(guardFallbackNeeded(state, null, rule.id, pkg))
        assertFalse(guardFallbackNeeded(null, pkg, rule.id, pkg))
        assertFalse(guardFallbackNeeded(state.copy(rules = listOf(rule.copy(enabled = false))), pkg, rule.id, pkg))
        assertFalse(guardFallbackNeeded(state.copy(rules = listOf(rule.copy(deleted = true))), pkg, rule.id, pkg))
        assertFalse(guardFallbackNeeded(state.copy(rules = listOf(rule.copy(id = "r2"))), pkg, rule.id, pkg))
    }

    @Test
    fun 新会话和紧急解锁后不再覆盖应用() {
        for (emergency in listOf(false, true)) {
            val session = Session("s1", rule.id, SessionMode.TIME, 0, deviceId = "dev", updatedAt = 0, emergency = emergency)
            val active = state.copy(runtime = mapOf(rule.id to RuleRuntime(rule.id, session = session)))
            assertFalse(guardFallbackNeeded(active, pkg, rule.id, pkg))
        }
    }
}
