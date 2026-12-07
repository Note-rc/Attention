package app.focusgate

import app.focusgate.core.AWAY_CLOSE_GRACE_MS
import app.focusgate.core.FsmContext
import app.focusgate.core.LeaveEvent
import app.focusgate.core.RuleMode
import app.focusgate.core.RuleRuntime
import app.focusgate.core.ReturnEvent
import app.focusgate.core.SessionEndedEffect
import app.focusgate.core.SessionStatus
import app.focusgate.core.StartTimeEvent
import app.focusgate.core.TickEvent
import app.focusgate.core.createDefaultRule
import app.focusgate.core.nextWakeAt
import app.focusgate.core.step
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Android 的“收起”策略(ctx.closedGraceMs):后台只暂停,收起连续满 3 分钟才结束;默认策略不受影响 */
class FsmClosedGraceTest {
    private val rule = createDefaultRule("r1", "dev", 0).copy(mode = RuleMode.TIME, graceLeaveSec = 60)
    private val default = FsmContext("dev", 480)
    private val android = FsmContext("dev", 480, closedGraceMs = AWAY_CLOSE_GRACE_MS)

    private fun started(ctx: FsmContext): RuleRuntime =
        step(RuleRuntime(rule.id), rule, StartTimeEvent(0, "s1", 5), ctx).runtime

    @Test
    fun 默认策略忽略收起标记_仍按离开宽限结束() {
        var rt = started(default)
        rt = step(rt, rule, LeaveEvent(1000, closed = true), default).runtime
        assertEquals(1000L, rt.session!!.leftAt)
        assertNull(rt.session!!.closedAt)
        assertEquals(61_000L, nextWakeAt(rt, rule))

        val ended = step(rt, rule, TickEvent(61_000), default)
        assertNull(ended.runtime.session)
        assertEquals(SessionStatus.ENDED, ended.effects.filterIsInstance<SessionEndedEffect>().single().session.status)
    }

    @Test
    fun android策略下后台没有结束时刻_多久都保留() {
        var rt = started(android)
        rt = step(rt, rule, LeaveEvent(1000, closed = false), android).runtime
        assertEquals(1000L, rt.session!!.leftAt)
        assertNull(rt.session!!.closedAt)
        assertNull(nextWakeAt(rt, rule, AWAY_CLOSE_GRACE_MS))

        val later = step(rt, rule, TickEvent(1000 + 24 * 3_600_000L), android)
        assertNotNull(later.runtime.session)
        assertTrue(later.effects.isEmpty())
    }

    @Test
    fun android策略下收起满三分钟结束_结束时刻取离开的那一刻() {
        var rt = started(android)
        rt = step(rt, rule, LeaveEvent(1000, closed = true), android).runtime
        assertEquals(1000L, rt.session!!.closedAt)
        val end = 1000 + AWAY_CLOSE_GRACE_MS
        assertEquals(end, nextWakeAt(rt, rule, AWAY_CLOSE_GRACE_MS))

        assertNotNull(step(rt, rule, TickEvent(end - 1), android).runtime.session)
        val ended = step(rt, rule, TickEvent(end), android)
        assertNull(ended.runtime.session)
        assertNull(ended.runtime.lockedUntil)
        val session = ended.effects.filterIsInstance<SessionEndedEffect>().single().session
        assertEquals(SessionStatus.ENDED, session.status)
        assertEquals(1000L, session.endedAt)
        assertNull(session.closedAt)
    }

    @Test
    fun android策略下已离开的会话在后台与收起之间切换() {
        var rt = started(android)
        rt = step(rt, rule, LeaveEvent(100, closed = false), android).runtime
        rt = step(rt, rule, LeaveEvent(200, closed = true), android).runtime
        assertEquals(100L, rt.session!!.leftAt)
        assertEquals(200L, rt.session!!.closedAt)

        // 已经是收起,重复上报不刷新起点
        rt = step(rt, rule, LeaveEvent(300, closed = true), android).runtime
        assertEquals(200L, rt.session!!.closedAt)

        // 变回后台:清除起点;再收起:从头计
        rt = step(rt, rule, LeaveEvent(400, closed = false), android).runtime
        assertNull(rt.session!!.closedAt)
        rt = step(rt, rule, LeaveEvent(500, closed = true), android).runtime
        assertEquals(500L, rt.session!!.closedAt)
    }

    @Test
    fun 回来后清除收起标记并顺延计时() {
        var rt = started(android)
        val deadline = rt.session!!.deadlineAt!!
        rt = step(rt, rule, LeaveEvent(1000, closed = true), android).runtime
        rt = step(rt, rule, ReturnEvent(61_000), android).runtime
        val s = rt.session!!
        assertNull(s.leftAt)
        assertNull(s.closedAt)
        assertEquals(60_000L, s.awayMs)
        assertEquals(deadline + 60_000, s.deadlineAt)
    }
}
