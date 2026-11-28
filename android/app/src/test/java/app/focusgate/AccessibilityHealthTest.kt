package app.focusgate

import app.focusgate.platform.ACCESSIBILITY_BIND_GRACE_MS
import app.focusgate.platform.AccessibilityHealth
import app.focusgate.platform.accessibilityHealth
import org.junit.Assert.assertEquals
import org.junit.Test

class AccessibilityHealthTest {
    @Test
    fun 设置里没开就是关闭_不管有没有连上() {
        assertEquals(AccessibilityHealth.OFF, accessibilityHealth(enabled = false, connected = false, waitedMs = 0))
        assertEquals(AccessibilityHealth.OFF, accessibilityHealth(enabled = false, connected = false, waitedMs = 60_000))
        // 刚被关掉、服务还没来得及断开的瞬间
        assertEquals(AccessibilityHealth.OFF, accessibilityHealth(enabled = false, connected = true, waitedMs = 0))
    }

    @Test
    fun 开着并且已连上就是运行中() {
        assertEquals(AccessibilityHealth.RUNNING, accessibilityHealth(enabled = true, connected = true, waitedMs = 0))
        // 连上之后等待时间不再有意义
        assertEquals(AccessibilityHealth.RUNNING, accessibilityHealth(enabled = true, connected = true, waitedMs = 60_000))
    }

    @Test
    fun 开着但还没连上_宽限期内算启动中_不能立刻报警() {
        assertEquals(AccessibilityHealth.STARTING, accessibilityHealth(enabled = true, connected = false, waitedMs = 0))
        assertEquals(
            AccessibilityHealth.STARTING,
            accessibilityHealth(enabled = true, connected = false, waitedMs = ACCESSIBILITY_BIND_GRACE_MS - 1),
        )
    }

    @Test
    fun 开着但超过宽限期仍没连上就是停摆_这就是被系统记成崩溃的情形() {
        assertEquals(
            AccessibilityHealth.STALLED,
            accessibilityHealth(enabled = true, connected = false, waitedMs = ACCESSIBILITY_BIND_GRACE_MS),
        )
        assertEquals(AccessibilityHealth.STALLED, accessibilityHealth(enabled = true, connected = false, waitedMs = 10 * 60_000))
    }
}
