package app.focusgate

import app.focusgate.core.CheckInAnswer
import app.focusgate.core.FinishAnswer
import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.MINUTE_MS
import app.focusgate.core.SessionStatus
import app.focusgate.core.TargetKind
import app.focusgate.core.createDefaultRule
import app.focusgate.data.MemoryStateStore
import app.focusgate.engine.Clock
import app.focusgate.engine.CmdResult
import app.focusgate.engine.Engine
import app.focusgate.engine.GateOpenResult
import app.focusgate.engine.ImportResult
import app.focusgate.engine.Platform
import app.focusgate.engine.SaveRuleResult
import app.focusgate.engine.ValidationError
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

private const val APP = "com.example.video"
/** 桌面:回到它算“收起”目标应用 */
private const val LAUNCHER = "com.example.launcher"

/** 受保护但不是桌面的应用(设置、拨号等):切到它只算后台 */
private const val SETTINGS = "com.example.settings"

/** 既不受控也不受保护的别的应用:切到它只算后台 */
private const val CHAT = "com.example.chat"

class FakeClock(var current: Long = 1_000_000_000_000L) : Clock {
    override fun now(): Long = current
    override fun tzOffsetMin(): Int = 480
    fun advanceMin(min: Int) {
        current += min * MINUTE_MS
    }
    fun advanceSec(sec: Int) {
        current += sec * 1000L
    }
}

class FakePlatform : Platform {
    val calls = mutableListOf<String>()
    var wake: Long? = null
    var overlay = true

    override fun scheduleWake(at: Long?) {
        wake = at
        calls += "wake:$at"
    }

    override fun launchGate(ruleId: String, packageName: String, ended: Boolean) {
        calls += "gate:$ruleId:$packageName:${if (ended) "ended" else "-"}"
    }

    override fun goHome() {
        calls += "home"
    }

    override fun notifyCheckIn(ruleId: String, ruleName: String, goalText: String?) {
        calls += "notify:$ruleId:${goalText ?: ""}"
    }

    override fun cancelCheckIn(ruleId: String) {
        calls += "cancel:$ruleId"
    }

    override fun overlayAvailable(): Boolean = overlay

    override fun isProtected(packageName: String): Boolean = packageName == LAUNCHER || packageName == SETTINGS

    override fun isHome(packageName: String): Boolean = packageName == LAUNCHER

    fun count(prefix: String) = calls.count { it.startsWith(prefix) }
    fun clear() = calls.clear()
}

class EngineTest {
    private lateinit var clock: FakeClock
    private lateinit var platform: FakePlatform
    private lateinit var store: MemoryStateStore
    private lateinit var engine: Engine
    private var idCounter = 0

    private fun newEngine(): Engine = Engine(store, clock, platform, newId = { "id-${++idCounter}" }, io = Dispatchers.Unconfined)

    @Before
    fun setUp() {
        clock = FakeClock()
        platform = FakePlatform()
        store = MemoryStateStore()
        engine = newEngine()
    }

    private fun draft(build: (GuardRule) -> GuardRule = { it }): GuardRule =
        build(
            createDefaultRule("r1", "dev", clock.now()).copy(
                name = "短视频",
                targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频")),
            ),
        )

    private fun addRule(build: (GuardRule) -> GuardRule = { it }): GuardRule = runBlocking {
        val r = engine.saveRule(draft(build))
        assertTrue("保存规则: $r", r is SaveRuleResult.Ok)
        (r as SaveRuleResult.Ok).rule
    }

    private fun state() = engine.state.value!!

    @Test
    fun 没有规则时打开应用无反应() = runBlocking {
        engine.onForeground(APP)
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 受控应用打开时弹出守门页并放行后不再重复() = runBlocking {
        addRule()
        engine.onForeground(APP)
        assertEquals(listOf("gate:r1:$APP:-"), platform.calls.filter { it.startsWith("gate") })

        val open = engine.gateOpen("r1")
        assertTrue(open is GateOpenResult.Gate)
        assertEquals(CmdResult.Ok(), engine.startGoal("r1", "写完周报初稿", 15))
        platform.clear()

        engine.onForeground(APP)
        assertEquals(0, platform.count("gate"))
        assertNotNull(state().runtime["r1"]?.session)
        assertTrue(engine.gateOpen("r1") is GateOpenResult.Allow)
    }

    @Test
    fun 一条规则管多个应用时守门页显示实际打开的应用名() = runBlocking {
        val news = "com.example.news"
        addRule {
            it.copy(targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频"), GuardTarget(TargetKind.ANDROID, news, "资讯")))
        }
        engine.onForeground(news)
        assertEquals(listOf("gate:r1:$news:-"), platform.calls.filter { it.startsWith("gate") })

        assertEquals("资讯", (engine.gateOpen("r1", news) as GateOpenResult.Gate).info.targetLabel)
        assertEquals("视频", (engine.gateOpen("r1", APP) as GateOpenResult.Gate).info.targetLabel)
        // 没有给出包名时退回第一个应用
        assertEquals("视频", (engine.gateOpen("r1") as GateOpenResult.Gate).info.targetLabel)
    }

    @Test
    fun 会话记录开始时实际打开的应用() = runBlocking {
        val news = "com.example.news"
        addRule {
            it.copy(targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频"), GuardTarget(TargetKind.ANDROID, news, "资讯")))
        }
        assertEquals(CmdResult.Ok(), engine.startGoal("r1", "写完周报初稿", 10, news))
        val session = state().runtime["r1"]?.session
        assertEquals(news, session?.targetValue)
        assertEquals("资讯", session?.targetLabel)

        // 结束后写进历史记录,统计按它显示应用名
        engine.finish("r1", FinishAnswer.DONE)
        assertEquals(news, state().sessions.single().targetValue)
    }

    @Test
    fun 只有一个应用的规则不传包名也能记录应用() = runBlocking {
        addRule()
        engine.startGoal("r1", "写完周报初稿", 15)
        val session = state().runtime["r1"]?.session
        assertEquals(APP, session?.targetValue)
        assertEquals("视频", session?.targetLabel)
    }

    @Test
    fun 多个应用的规则不传包名时不猜应用() = runBlocking {
        addRule {
            it.copy(targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频"), GuardTarget(TargetKind.ANDROID, "com.example.news", "资讯")))
        }
        engine.startGoal("r1", "写完周报初稿", 15)
        val session = state().runtime["r1"]?.session
        assertNull(session?.targetValue)
        assertNull(session?.targetLabel)
    }

    @Test
    fun 非法参数被拒绝并带错误码() = runBlocking {
        addRule()
        assertEquals(CmdResult.Fail("goal_too_short"), engine.startGoal("r1", "短", 10))
        assertEquals(CmdResult.Fail("invalid_interval"), engine.startGoal("r1", "写完周报初稿", 7))
        assertEquals(CmdResult.Fail("not_found"), engine.startGoal("nope", "写完周报初稿", 5))
        assertEquals(CmdResult.Fail("no_prompt"), engine.answer("r1", CheckInAnswer.DONE))
        assertEquals(CmdResult.Fail("no_goal_session"), engine.finish("r1", FinishAnswer.DONE))
    }

    @Test
    fun 离开期间询问计时暂停_切回来接着算_不会在后台询问() = runBlocking {
        addRule { it.copy(graceLeaveSec = 1800) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(2)

        // 切到别的应用(后台)待了 10 分钟,远超 5 分钟的询问间隔,但这段时间不算
        engine.onForeground(CHAT)
        platform.clear()
        clock.advanceMin(10)
        engine.tick()
        assertEquals(0, platform.count("notify"))
        assertNotNull(state().runtime["r1"]?.session)
        assertNull(state().runtime["r1"]?.session?.awaitingAnswerSince)

        // 切回来:还剩 3 分钟,不是已经到点
        engine.onForeground(APP)
        val s = state().runtime["r1"]!!.session!!
        assertNull(s.leftAt)
        assertEquals(clock.current + 3 * MINUTE_MS, s.nextCheckInAt)
        assertNull(s.awaitingAnswerSince)

        clock.advanceMin(2)
        engine.tick()
        assertNull(state().runtime["r1"]!!.session!!.awaitingAnswerSince)
        clock.advanceMin(1)
        engine.tick()
        assertNotNull(state().runtime["r1"]!!.session!!.awaitingAnswerSince)
    }

    @Test
    fun 后台一天仍保留会话_返回续计且不重复守门() = runBlocking {
        addRule { it.copy(graceLeaveSec = 60) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        val id = state().runtime["r1"]!!.session!!.id
        clock.advanceMin(2)
        engine.onForeground(CHAT)
        assertNull(state().runtime["r1"]!!.session!!.closedAt)
        assertNull(platform.wake)
        platform.clear()
        clock.advanceMin(24 * 60)
        engine.tick()
        assertEquals(id, state().runtime["r1"]?.session?.id)
        assertTrue(state().sessions.isEmpty())
        engine.onForeground(APP)
        assertEquals(0, platform.count("gate"))
        val resumed = state().runtime["r1"]!!.session!!
        assertEquals(id, resumed.id)
        assertEquals(clock.current + 3 * MINUTE_MS, resumed.nextCheckInAt)
        assertEquals(2 * MINUTE_MS, app.focusgate.core.usedMs(resumed, clock.current))
    }

    @Test
    fun 锁屏满三分钟结束会话_解锁后重新守门() = runBlocking {
        // 规则里的离开宽限秒数 Android 不读
        addRule { it.copy(graceLeaveSec = 3600) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        clock.advanceMin(2)
        engine.onScreen(false)
        val lockedAt = clock.current
        assertEquals(lockedAt + 3 * MINUTE_MS, platform.wake)

        clock.advanceSec(179)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)
        assertTrue(state().sessions.isEmpty())

        platform.clear()
        clock.advanceSec(1)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        val ended = state().sessions.single()
        assertEquals(SessionStatus.ENDED, ended.status)
        assertEquals(lockedAt, ended.endedAt)
        assertEquals(2 * MINUTE_MS, app.focusgate.core.usedMs(ended, clock.current))
        assertNull(platform.wake)

        // 解锁后目标在前台,没有会话,重新守门
        platform.clear()
        engine.onScreen(true)
        assertEquals(1, platform.count("gate"))
    }

    @Test
    fun 锁屏时目标在前台没有会话_解锁后弹守门页() = runBlocking {
        addRule()
        engine.onForeground(APP)
        platform.clear()
        engine.onScreen(false)
        assertEquals(0, platform.count("gate"))
        engine.onScreen(true)
        assertEquals(1, platform.count("gate"))
    }

    @Test
    fun 锁屏期间的前台事件只记录_解锁后按最新前台处理() = runBlocking {
        addRule { it.copy(graceLeaveSec = 1800) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        engine.onScreen(false)
        platform.clear()

        // 锁屏期间收到前台事件(例如锁屏界面唤起其他应用),不能当成在使用
        engine.onForeground(LAUNCHER)
        assertNull(engine.foreground.value)
        assertEquals(0, platform.count("gate"))

        engine.onScreen(true)
        assertEquals(LAUNCHER, engine.foreground.value)
        assertNotNull(state().runtime["r1"]?.session?.leftAt)
    }

    @Test
    fun 锁屏期间目标会话不询问_解锁后按剩余时间继续询问() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(4)
        engine.onScreen(false)
        assertNull(engine.foreground.value)
        assertNotNull(state().runtime["r1"]?.session?.leftAt)
        assertNotNull(state().runtime["r1"]?.session?.closedAt)
        platform.clear()

        // 锁屏 2 分钟,加上之前的 4 分钟超过 5 分钟的询问间隔,但这段时间不算使用时间,不会询问也不会发通知
        clock.advanceMin(2)
        engine.tick()
        assertEquals(0, platform.count("notify"))
        assertNull(state().runtime["r1"]?.session?.awaitingAnswerSince)

        // 解锁后还剩 1 分钟
        engine.onScreen(true)
        val s = state().runtime["r1"]!!.session!!
        assertNull(s.leftAt)
        assertEquals(2 * MINUTE_MS, s.awayMs)
        assertEquals(clock.current + 1 * MINUTE_MS, s.nextCheckInAt)

        clock.advanceMin(1)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session?.awaitingAnswerSince)
    }

    @Test
    fun 切走期间目标会话不询问_长时间在后台仍保留目标且使用时长不含离开() = runBlocking {
        addRule { it.copy(graceLeaveSec = 600) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(2)
        engine.onForeground(CHAT)
        platform.clear()
        clock.advanceMin(5)
        engine.tick()
        assertEquals(0, platform.count("notify"))
        assertNotNull(state().runtime["r1"]?.session)

        val id = state().runtime["r1"]!!.session!!.id
        // 回来接着用,又在后台待了很久
        engine.onForeground(APP)
        clock.advanceMin(1)
        engine.onForeground(CHAT)
        clock.advanceMin(11)
        engine.tick()
        val paused = state().runtime["r1"]!!.session!!
        assertEquals(id, paused.id)
        assertEquals(5 * MINUTE_MS, paused.awayMs)
        assertTrue(state().sessions.isEmpty())
        // 实际用了 2 + 1 = 3 分钟
        assertEquals(3 * MINUTE_MS, app.focusgate.core.usedMs(paused, clock.current))
        engine.onForeground(APP)
        val resumed = state().runtime["r1"]!!.session!!
        assertEquals(id, resumed.id)
        assertEquals("写完周报初稿", resumed.goalText)
        assertEquals(clock.current + 2 * MINUTE_MS, resumed.nextCheckInAt)
        assertEquals(16 * MINUTE_MS, resumed.awayMs)
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 多次离开后返回仍是同一会话_剩余时间不重置() = runBlocking {
        addRule { it.copy(graceLeaveSec = 60, checkInIntervalMin = 30) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 30)

        engine.onForeground(LAUNCHER)
        assertNotNull(state().runtime["r1"]?.session?.leftAt)
        val next = state().runtime["r1"]!!.session!!.nextCheckInAt
        clock.advanceSec(30)
        engine.onForeground(APP)
        assertNull(state().runtime["r1"]?.session?.leftAt)
        assertNull(state().runtime["r1"]?.session?.closedAt)
        // 离开的 30 秒不算使用时间
        assertEquals(next + 30_000, state().runtime["r1"]?.session?.nextCheckInAt)
        assertEquals(0, state().sessions.size)

        engine.onForeground(LAUNCHER)
        clock.advanceSec(61)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)
        assertTrue(state().sessions.isEmpty())
        engine.onForeground(APP)
        val resumed = state().runtime["r1"]!!.session!!
        assertEquals(91_000L, resumed.awayMs)
        assertEquals(next + 91_000, resumed.nextCheckInAt)
    }

    @Test
    fun 旧规则设为立即结束也会续计_后台期间进程重启后会话和剩余时间仍保留() = runBlocking {
        addRule { it.copy(graceLeaveSec = 0) }
        engine.onForeground(APP)
        engine.startGoal("r1", "继续阅读这本书", 5)
        val id = state().runtime["r1"]!!.session!!.id
        clock.advanceMin(2)
        engine.onForeground(CHAT)
        assertNull(platform.wake)
        clock.advanceMin(24 * 60)
        engine = newEngine()
        engine.start()
        platform.clear()
        engine.onForeground(APP)
        val resumed = state().runtime["r1"]!!.session!!
        assertEquals(id, resumed.id)
        assertEquals(0, platform.count("gate"))
        assertEquals(2 * MINUTE_MS, app.focusgate.core.usedMs(resumed, clock.current))
        assertEquals(clock.current + 3 * MINUTE_MS, resumed.nextCheckInAt)
        assertTrue(state().sessions.isEmpty())
    }

    @Test
    fun 回到桌面满三分钟结束会话_使用时长不含收起期间() = runBlocking {
        addRule { it.copy(graceLeaveSec = 3600) }
        engine.onForeground(APP)
        engine.startGoal("r1", "继续阅读这本书", 5)
        clock.advanceMin(2)
        engine.onForeground(LAUNCHER)
        val closedAt = clock.current
        assertEquals(closedAt, state().runtime["r1"]!!.session!!.closedAt)
        assertEquals(closedAt + 3 * MINUTE_MS, platform.wake)
        platform.clear()

        clock.advanceSec(179)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)
        assertTrue(state().sessions.isEmpty())

        clock.advanceSec(1)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        val ended = state().sessions.single()
        assertEquals(SessionStatus.ENDED, ended.status)
        assertEquals(closedAt, ended.endedAt)
        assertNull(ended.closedAt)
        assertEquals(2 * MINUTE_MS, app.focusgate.core.usedMs(ended, clock.current))
        // 自动结束时没有守门页,也没有通知
        assertEquals(0, platform.count("gate"))
        assertEquals(0, platform.count("notify"))
        assertNull(platform.wake)

        // 再打开目标要重新守门
        engine.onForeground(APP)
        assertEquals(1, platform.count("gate"))
    }

    @Test
    fun 回到桌面不满三分钟回来_仍是同一会话() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        val id = state().runtime["r1"]!!.session!!.id
        clock.advanceMin(2)
        engine.onForeground(LAUNCHER)
        clock.advanceSec(170)
        platform.clear()
        engine.onForeground(APP)
        val s = state().runtime["r1"]!!.session!!
        assertEquals(id, s.id)
        assertNull(s.leftAt)
        assertNull(s.closedAt)
        assertEquals(0, platform.count("gate"))
        assertEquals(clock.current + 8 * MINUTE_MS, s.nextCheckInAt)

        // 回来后唤醒回到按剩余时间询问
        assertEquals(s.nextCheckInAt, platform.wake)
    }

    @Test
    fun 离开太久后唤醒来晚了_回来时先结束旧会话再守门() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        val id = state().runtime["r1"]!!.session!!.id
        engine.onForeground(LAUNCHER)
        // 系统没有按时唤醒,过了很久才回到目标
        clock.advanceMin(60)
        platform.clear()
        engine.onForeground(APP)
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        assertEquals(id, state().sessions.single().id)
        assertEquals(1, platform.count("gate"))
        assertNull(state().runtime["r1"]?.session)
    }

    @Test
    fun 在收起与后台之间切换_收起的起点重新计() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        engine.onForeground(LAUNCHER)
        clock.advanceMin(2)

        // 从桌面打开别的应用:不再是收起,没有结束时刻,在后台待多久都保留
        engine.onForeground(CHAT)
        assertNull(state().runtime["r1"]!!.session!!.closedAt)
        assertNull(platform.wake)
        clock.advanceMin(30)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)

        // 又回到桌面:收起的起点重新计
        engine.onForeground(LAUNCHER)
        val closedAt = clock.current
        assertEquals(closedAt, state().runtime["r1"]!!.session!!.closedAt)
        assertEquals(closedAt + 3 * MINUTE_MS, platform.wake)
        clock.advanceMin(2)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)
        clock.advanceMin(1)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
    }

    @Test
    fun 设置等受保护的应用只算后台_不会因收起结束() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        engine.onForeground(SETTINGS)
        assertNotNull(state().runtime["r1"]!!.session!!.leftAt)
        assertNull(state().runtime["r1"]!!.session!!.closedAt)
        assertNull(platform.wake)
        clock.advanceMin(30)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)
        assertTrue(state().sessions.isEmpty())
    }

    @Test
    fun 后台期间熄屏_从熄屏时刻起满三分钟结束() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 15)
        engine.onForeground(CHAT)
        clock.advanceMin(20)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)

        // 熄屏才开始计这 3 分钟,之前在后台的 20 分钟不算
        engine.onScreen(false)
        val offAt = clock.current
        assertEquals(offAt, state().runtime["r1"]!!.session!!.closedAt)
        clock.advanceMin(2)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session)
        clock.advanceMin(1)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
    }

    @Test
    fun 收起期间进程重启_超时后会话仍会结束() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        clock.advanceMin(1)
        engine.onForeground(LAUNCHER)
        val closedAt = clock.current

        engine = newEngine()
        engine.start()
        assertEquals(closedAt + 3 * MINUTE_MS, platform.wake)
        assertNotNull(state().runtime["r1"]?.session)

        clock.advanceMin(3)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
    }

    @Test
    fun 目标会话到点询问_浮层可用时不发通知() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        platform.clear()

        clock.advanceMin(5)
        engine.tick()
        assertEquals(0, platform.count("notify"))
        assertNotNull(state().runtime["r1"]?.session?.awaitingAnswerSince)
    }

    @Test
    fun 目标会话到点询问_浮层不可用时发通知() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        platform.overlay = false
        platform.clear()
        clock.advanceMin(5)
        engine.tick()
        assertEquals(listOf("notify:r1:写完周报初稿"), platform.calls.filter { it.startsWith("notify") })

        // 回答后取消通知
        platform.clear()
        assertEquals(CmdResult.Ok(), engine.answer("r1", CheckInAnswer.NOT_YET))
        assertTrue(platform.calls.contains("cancel:r1"))
    }

    @Test
    fun 询问未回答时两分钟后再次提醒() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(5)
        engine.tick()
        platform.overlay = false
        platform.clear()
        clock.advanceMin(2)
        engine.tick()
        assertEquals(1, platform.count("notify"))
    }

    @Test
    fun 回答完成后会话结束_重新显示守门页() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(5)
        engine.tick()
        platform.clear()

        assertEquals(CmdResult.Ok(), engine.answer("r1", CheckInAnswer.DONE))
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        assertEquals(1, state().sessions.single().checkIns.size)
        assertTrue(platform.calls.contains("gate:r1:$APP:ended"))
        assertTrue(platform.calls.contains("cancel:r1"))
    }

    @Test
    fun 连续还没完成触发建议离开_结束并离开回桌面() = runBlocking {
        addRule { it.copy(maxNotDoneCount = 2) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        clock.advanceMin(10)
        engine.tick()
        assertEquals(CmdResult.Ok(suggestLeave = false), engine.answer("r1", CheckInAnswer.NOT_YET))
        clock.advanceMin(10)
        engine.tick()
        assertEquals(CmdResult.Ok(suggestLeave = true), engine.answer("r1", CheckInAnswer.NOT_YET))
        // 升级后间隔减半
        assertEquals(5, state().runtime["r1"]?.session?.checkInIntervalMin)

        platform.clear()
        assertEquals(CmdResult.Ok(), engine.finish("r1", FinishAnswer.GIVE_UP, leave = true))
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        assertTrue(platform.calls.contains("home"))
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 连续10次还没完成强制结束并回桌面() = runBlocking {
        addRule { it.copy(maxNotDoneCount = 2) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 10)
        for (i in 1..9) {
            val next = state().runtime["r1"]!!.session!!.nextCheckInAt
            clock.current = next
            engine.tick()
            assertEquals(CmdResult.Ok(suggestLeave = i >= 2), engine.answer("r1", CheckInAnswer.NOT_YET))
        }
        val tenthAt = state().runtime["r1"]!!.session!!.nextCheckInAt
        clock.current = tenthAt
        engine.tick()
        platform.clear()
        assertEquals(CmdResult.Ok(suggestLeave = false), engine.answer("r1", CheckInAnswer.NOT_YET))

        assertNull(state().runtime["r1"]?.session)
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        assertEquals(tenthAt, state().sessions.single().endedAt)
        assertTrue(platform.calls.contains("home"))
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 修改规则立即生效() = runBlocking {
        addRule()
        val edited = engine.saveRule(draft { it.copy(maxNotDoneCount = 5, checkInIntervalMin = 10) }) as SaveRuleResult.Ok
        assertEquals(5, edited.rule.maxNotDoneCount)
        assertEquals(5, state().rules.single().maxNotDoneCount)
        assertEquals(10, state().rules.single().checkInIntervalMin)
        assertNull(platform.wake)
    }

    @Test
    fun 没有实际变化时不刷新更新时间() = runBlocking {
        addRule()
        val before = state().rules.single()
        clock.advanceMin(1)
        engine.saveRule(draft { it })
        assertEquals(before.updatedAt, state().rules.single().updatedAt)
    }

    @Test
    fun 校验失败返回错误码() = runBlocking {
        addRule()
        val empty = engine.saveRule(draft { it.copy(name = "  ") })
        assertEquals(SaveRuleResult.Fail(ValidationError.NAME_EMPTY), empty)

        val other = createDefaultRule("r2", "dev", clock.now()).copy(
            name = "另一个",
            targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频")),
        )
        val conflict = engine.saveRule(other)
        assertEquals(SaveRuleResult.Fail(ValidationError.TARGET_CONFLICT, "短视频"), conflict)

        assertEquals(SaveRuleResult.Fail(ValidationError.INTERVAL_INVALID), engine.saveRule(draft { it.copy(checkInIntervalMin = 0) }))
        assertEquals(SaveRuleResult.Fail(ValidationError.MAX_NOT_DONE_INVALID), engine.saveRule(draft { it.copy(maxNotDoneCount = 21) }))
    }

    @Test
    fun 禁用规则立即生效并结束进行中的会话() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 15)
        engine.saveRule(draft { it.copy(enabled = false) })
        assertFalse(state().rules.single().enabled)
        assertNull(state().runtime["r1"])
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        platform.clear()
        engine.onForeground(LAUNCHER)
        engine.onForeground(APP)
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 删除规则立即生效() = runBlocking {
        addRule()
        engine.saveRule(draft { it.copy(deleted = true) })
        assertTrue(state().rules.single().deleted)
    }

    @Test
    fun 重启后从存储恢复状态并重设唤醒() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 15)
        val expectedWake = platform.wake
        assertNotNull(expectedWake)

        // 模拟进程被杀:全新的引擎和平台,共用同一份存储
        val platform2 = FakePlatform()
        val engine2 = Engine(store, clock, platform2, newId = { "x-${++idCounter}" }, io = Dispatchers.Unconfined)
        engine2.start()
        assertEquals(expectedWake, platform2.wake)
        assertEquals("r1", engine2.state.value!!.runtime["r1"]!!.ruleId)

        clock.advanceMin(15)
        engine2.onForeground(APP)
        assertNotNull(engine2.state.value!!.runtime["r1"]!!.session!!.awaitingAnswerSince)
    }

    @Test
    fun 导出再导入互通() = runBlocking {
        addRule()
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(5)
        engine.tick()
        engine.answer("r1", CheckInAnswer.DONE)
        val json = engine.exportData()
        assertTrue(json.contains("\"version\": 1"))
        assertTrue(json.contains("\"kind\": \"android\""))

        val store2 = MemoryStateStore()
        val engine2 = Engine(store2, clock, FakePlatform(), newId = { "y-${++idCounter}" }, io = Dispatchers.Unconfined)
        assertEquals(ImportResult.Ok(rules = 1, sessions = 1), engine2.importData(json))
        assertEquals(1, engine2.state.value!!.rules.size)
        assertEquals(1, engine2.state.value!!.sessions.size)
        // 再导入一次保持幂等
        engine2.importData(json)
        assertEquals(1, engine2.state.value!!.rules.size)
        assertEquals(1, engine2.state.value!!.sessions.size)
    }

    @Test
    fun 导出时过滤仅本设备的ios和harmony目标且不改本地状态() = runBlocking {
        addRule {
            it.copy(
                targets = listOf(
                    GuardTarget(TargetKind.ANDROID, APP, "视频"),
                    GuardTarget(TargetKind.WEB, "youtube.com", "youtube.com"),
                    GuardTarget(TargetKind.IOS, "opaque-ios-token"),
                    GuardTarget(TargetKind.HARMONY, "opaque-harmony-token"),
                ),
            )
        }
        val json = engine.exportData()
        assertTrue(json.contains("\"kind\": \"android\""))
        assertTrue(json.contains("\"kind\": \"web\""))
        assertFalse(json.contains("\"kind\": \"ios\""))
        assertFalse(json.contains("\"kind\": \"harmony\""))
        // 本地状态不受影响
        assertEquals(
            listOf(TargetKind.ANDROID, TargetKind.WEB, TargetKind.IOS, TargetKind.HARMONY),
            state().rules.single().targets.map { it.kind },
        )
    }

    @Test
    fun 导入无效数据被拒绝() = runBlocking {
        assertEquals(ImportResult.Fail("invalid_json"), engine.importData("不是 json"))
        assertEquals(ImportResult.Fail("invalid_json"), engine.importData("{\"rules\": []}"))
        addRule()
        val exported = engine.exportData()
        val badRange = exported.replace("\"checkInIntervalMin\": 15", "\"checkInIntervalMin\": 0")
        assertEquals(ImportResult.Fail("invalid_json"), engine.importData(badRange))
    }

    @Test
    fun 能导入Chrome端导出的网站规则并原样保留() = runBlocking {
        val chrome = """
            {"version":1,"exportedAt":5,"rules":[{"id":"w1","name":"视频站","targets":[{"kind":"web","value":"youtube.com","label":"youtube.com","addedAt":1}],
            "enabled":true,"mode":"ask","defaultDurationMin":15,"durationOptionsMin":[5,10,15,30],"lockoutMin":30,"checkInIntervalMin":15,
            "graceLeaveSec":60,"maxNotDoneCount":3,"strictness":"friction","pendingChange":{"patch":{"lockoutMin":0},"effectiveAt":9},
            "deviceId":"chrome-1","schemaVersion":1,"updatedAt":3,"deleted":false}],
            "sessions":[],"settings":{"cooldownMin":10,"notificationsEnabled":true,"deviceId":"chrome-1","schemaVersion":1,"updatedAt":3,"deleted":false}}
        """.trimIndent()
        assertEquals(ImportResult.Ok(1, 0), engine.importData(chrome))
        val rule = state().rules.single()
        assertEquals(TargetKind.WEB, rule.targets.single().kind)
        // 旧版本导出的模式、时长、锁定、绕过强度和冷静期字段都被忽略,读出来就是普通的目标规则
        assertEquals(15, rule.checkInIntervalMin)
        assertEquals(3, rule.maxNotDoneCount)
        // web 目标不参与 Android 前台匹配
        engine.onForeground("youtube.com")
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 旧版本的已完成和已放弃状态导入后都按自己结束处理() = runBlocking {
        // 时间戳要在历史保留期内,否则会被清理掉
        val t = clock.now()
        fun old(id: String, status: String) =
            """{"id":"$id","ruleId":"r1","goalText":"写完周报初稿","checkInIntervalMin":10,"nextCheckInAt":$t,"startedAt":${t - 2},"endedAt":${t - 1},""" +
                """"checkIns":[],"status":"$status","deviceId":"chrome-1","schemaVersion":1,"updatedAt":$t,"deleted":false}"""
        val json = """{"version":1,"exportedAt":5,"rules":[],"sessions":[${old("s1", "completed")},${old("s2", "abandoned")}]}"""
        assertEquals(ImportResult.Ok(0, 2), engine.importData(json))
        assertEquals(listOf(SessionStatus.ENDED, SessionStatus.ENDED), state().sessions.sortedBy { it.id }.map { it.status })
        // 导出时只写新的状态名
        val exported = engine.exportData()
        assertTrue(exported.contains("\"status\": \"ended\""))
        assertFalse(exported.contains("completed") || exported.contains("abandoned"))
    }

    @Test
    fun 导入时丢弃旧版本的限定时长会话() = runBlocking {
        val t = clock.now()
        fun time(id: String, status: String) =
            """{"id":"$id","ruleId":"r1","mode":"time","startedAt":${t - 2},"endedAt":${t - 1},"deadlineAt":$t,""" +
                """"checkIns":[],"status":"$status","deviceId":"chrome-1","schemaVersion":1,"updatedAt":$t,"deleted":false}"""
        fun goal(id: String) =
            """{"id":"$id","ruleId":"r1","mode":"goal","goalText":"写完周报初稿","checkInIntervalMin":10,"nextCheckInAt":$t,""" +
                """"startedAt":${t - 2},"endedAt":${t - 1},"checkIns":[],"status":"ended","deviceId":"chrome-1","schemaVersion":1,"updatedAt":$t,"deleted":false}"""
        val json = """{"version":1,"exportedAt":5,"rules":[],"sessions":[${time("t1", "expired")},${time("t2", "ended")},${time("t3", "completed")},${goal("g1")}]}"""
        // 时间类会话(含结束的)直接丢弃,带目标的旧会话保留;旧的 mode 字段被忽略
        assertEquals(ImportResult.Ok(0, 1), engine.importData(json))
        assertEquals(listOf("g1"), state().sessions.map { it.id })
    }

    @Test
    fun 受保护的应用不会被守门() = runBlocking {
        addRule { it.copy(targets = it.targets + GuardTarget(TargetKind.ANDROID, LAUNCHER, "桌面")) }
        platform.clear()
        engine.onForeground(LAUNCHER)
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 每次落盘只在状态变化时发生() = runBlocking {
        addRule()
        val saves = store.saveCount
        engine.tick()
        engine.tick()
        engine.onForeground(LAUNCHER)
        assertEquals(saves, store.saveCount)
    }
}
