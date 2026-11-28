package app.focusgate

import app.focusgate.core.MINUTE_MS
import app.focusgate.core.Session
import app.focusgate.core.SessionMode
import app.focusgate.core.SessionStatus
import app.focusgate.engine.perTargetTotals
import app.focusgate.engine.targetNameOf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

private const val NOW = 1_000_000_000_000L

private fun session(
    id: String,
    minutes: Int,
    targetValue: String?,
    targetLabel: String?,
    status: SessionStatus = SessionStatus.EXPIRED,
): Session {
    val start = NOW - 60 * MINUTE_MS
    return Session(
        id = id,
        ruleId = "r1",
        mode = SessionMode.TIME,
        status = status,
        startedAt = start,
        endedAt = start + minutes * MINUTE_MS,
        deadlineAt = start + minutes * MINUTE_MS,
        deviceId = "dev",
        updatedAt = start,
        targetValue = targetValue,
        targetLabel = targetLabel,
    )
}

/** 统计页按应用拆分:应用名取记录时的名字,没有名字退回包名,旧记录单独归一组 */
class StatsTest {
    @Test
    fun 应用名优先用记录的名字_没有时退回包名() {
        assertEquals("哔哩哔哩", targetNameOf(session("a", 5, "tv.danmaku.bili", "哔哩哔哩")))
        assertEquals("tv.danmaku.bili", targetNameOf(session("b", 5, "tv.danmaku.bili", null)))
        assertNull(targetNameOf(session("c", 5, null, null)))
    }

    @Test
    fun 按应用分组并把用时多的排前面() {
        val list = listOf(
            session("a", 5, "com.zhihu.android", "知乎"),
            session("b", 20, "tv.danmaku.bili", "哔哩哔哩"),
            session("c", 10, "com.zhihu.android", "知乎"),
        )
        val result = perTargetTotals(list, NOW)
        assertEquals(listOf("tv.danmaku.bili", "com.zhihu.android"), result.map { it.key })
        assertEquals(listOf("哔哩哔哩", "知乎"), result.map { it.name })
        assertEquals(20, result[0].totals.minutes)
        assertEquals(2, result[1].totals.count)
        assertEquals(15, result[1].totals.minutes)
    }

    @Test
    fun 没记录应用的旧会话归为一组且没有名字() {
        val list = listOf(
            session("a", 5, null, null),
            session("b", 8, "com.zhihu.android", "知乎"),
            session("c", 3, null, null),
        )
        val result = perTargetTotals(list, NOW)
        val legacy = result.single { it.key.isEmpty() }
        assertNull(legacy.name)
        assertEquals(2, legacy.totals.count)
        assertEquals(8, legacy.totals.minutes)
    }
}
