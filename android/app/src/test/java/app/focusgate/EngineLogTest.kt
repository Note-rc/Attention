package app.focusgate

import app.focusgate.core.FinishAnswer
import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.TargetKind
import app.focusgate.core.createDefaultRule
import app.focusgate.data.MemoryStateStore
import app.focusgate.engine.Engine
import app.focusgate.engine.SaveRuleResult
import app.focusgate.log.LogLevel
import app.focusgate.log.Logger
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.util.concurrent.CopyOnWriteArrayList

private const val APP = "com.example.video"
private const val LAUNCHER = "com.example.launcher"
private const val CHAT = "com.example.chat"
private const val GOAL = "写完周报初稿"

/** 测试用日志:把每条日志记成 `级别/模块 内容` 存在内存里 */
private class RecordingLogger : Logger {
    val lines = CopyOnWriteArrayList<String>()

    override fun log(level: LogLevel, tag: String, message: String, error: Throwable?) {
        lines += "${level.letter}/$tag $message"
    }

    fun find(vararg parts: String): String? = lines.firstOrNull { line -> parts.all { it in line } }

    fun clear() = lines.clear()
}

/**
 * 引擎日志:排查“会话为什么结束”要靠它,所以结束原因、收起了多久、比应有时刻晚了多久、由哪个入口结算,
 * 都必须稳定地出现在日志里。
 */
class EngineLogTest {
    private lateinit var clock: FakeClock
    private lateinit var platform: FakePlatform
    private lateinit var log: RecordingLogger
    private lateinit var engine: Engine

    @Before
    fun setUp() {
        clock = FakeClock()
        platform = FakePlatform()
        log = RecordingLogger()
        engine = Engine(MemoryStateStore(), clock, platform, newId = { "session-id-1" }, io = Dispatchers.Unconfined, log = log)
    }

    private fun addRule(build: (GuardRule) -> GuardRule = { it }) = runBlocking {
        val draft = build(
            createDefaultRule("rule-1", "dev", clock.now()).copy(
                name = "短视频",
                targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频")),
            ),
        )
        assertTrue(engine.saveRule(draft) is SaveRuleResult.Ok)
    }

    private suspend fun startSession() {
        engine.onForeground(APP)
        engine.startGoal("rule-1", GOAL, 10)
    }

    @Test
    fun 唤醒准点结算超时_记录原因和零延迟() = runBlocking {
        addRule()
        startSession()
        engine.onForeground(LAUNCHER)
        log.clear()

        clock.advanceMin(3)
        engine.tick()

        val end = log.find("session END", "reason=timeout")
        assertTrue("应记录超时结束: ${log.lines}", end != null)
        assertTrue(end!!, "closedFor=180s" in end)
        assertTrue(end, "lateBy=0s" in end)
        assertTrue(end, "by=tick" in end)
        assertTrue(end, "rule=短视频(rule-1)" in end)
    }

    @Test
    fun 唤醒迟到时_由返回事件补算结束_日志记下迟到多久() = runBlocking {
        addRule()
        startSession()
        engine.onForeground(LAUNCHER)
        log.clear()

        // 没有任何 tick,10 分钟后用户重新打开目标:会话是在这次前台事件里才被补算结束的
        clock.advanceMin(10)
        engine.onForeground(APP)

        val end = log.find("session END", "reason=timeout")
        assertTrue("应记录超时结束: ${log.lines}", end != null)
        assertTrue(end!!, "closedFor=600s" in end)
        // 应该在 3 分钟时结束,实际 10 分钟才处理,迟到 7 分钟
        assertTrue(end, "lateBy=420s" in end)
        assertTrue(end, "by=foreground" in end)
        // 结束后立刻要求显示守门页
        assertTrue(log.find("gate 请求显示守门页") != null)
    }

    @Test
    fun 用户主动结束_记录为finish而不是timeout() = runBlocking {
        addRule()
        startSession()
        log.clear()

        engine.finish("rule-1", FinishAnswer.DONE)

        assertTrue(log.find("session END", "reason=finish:DONE") != null)
        assertTrue(log.find("reason=timeout") == null)
    }

    @Test
    fun 切到别的应用只记离开_不结束会话() = runBlocking {
        addRule()
        startSession()
        log.clear()

        engine.onForeground(CHAT)
        clock.advanceMin(30)
        engine.tick()

        assertTrue(log.find("leave closed=false") != null)
        assertTrue(log.find("presence", "fg=$CHAT", "closed=false") != null)
        assertTrue("后台期间不应结束: ${log.lines}", log.find("session END") == null)
    }

    @Test
    fun 回桌面记为收起_并记录判定依据() = runBlocking {
        addRule()
        startSession()
        log.clear()

        engine.onForeground(LAUNCHER)

        assertTrue(log.find("leave closed=true") != null)
        assertTrue(log.find("presence", "fg=$LAUNCHER", "home=true", "closed=true") != null)
    }

    @Test
    fun 熄屏记为收起() = runBlocking {
        addRule()
        startSession()
        log.clear()

        engine.onScreen(false)

        assertTrue(log.find("presence", "screen=off", "closed=true") != null)
        assertTrue(log.find("leave closed=true") != null)
    }

    @Test
    fun 规则被停用结束会话_记录原因() = runBlocking {
        addRule()
        startSession()
        log.clear()

        addRule { it.copy(enabled = false) }

        assertTrue("应记录停用导致的结束: ${log.lines}", log.find("session END", "reason=rule_disabled") != null)
    }

    @Test
    fun 预约唤醒时记录时刻和剩余时间() = runBlocking {
        addRule()
        startSession()
        log.clear()

        engine.onForeground(LAUNCHER)

        assertTrue(log.find("wake 预约", "in=180s") != null)
    }

    @Test
    fun 日志不包含用户写的目标文本() = runBlocking {
        addRule()
        startSession()
        engine.onForeground(LAUNCHER)
        clock.advanceMin(3)
        engine.tick()
        engine.onForeground(APP)

        assertFalse("日志不能泄露目标文本: ${log.lines}", log.lines.any { GOAL in it })
    }

    @Test
    fun 没有变化的定时结算不刷屏() = runBlocking {
        addRule()
        startSession()
        log.clear()

        engine.tick()
        engine.tick()

        // 每次 tick 只记一行入口信息,不会为每条规则重复记状态机步骤
        assertEquals(2, log.lines.count { it.startsWith("I/engine tick") })
        assertEquals(2, log.lines.size)
    }
}
