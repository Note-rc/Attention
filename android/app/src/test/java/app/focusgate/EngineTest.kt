package app.focusgate

import app.focusgate.core.CheckInAnswer
import app.focusgate.core.FinishAnswer
import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.MINUTE_MS
import app.focusgate.core.RuleMode
import app.focusgate.core.SessionStatus
import app.focusgate.core.Strictness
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
private const val LAUNCHER = "com.example.launcher"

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

    override fun launchGate(ruleId: String, packageName: String, ended: SessionStatus?) {
        calls += "gate:$ruleId:$packageName:${ended?.name ?: "-"}"
    }

    override fun launchBlocked(ruleId: String, packageName: String) {
        calls += "blocked:$ruleId:$packageName"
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

    override fun isProtected(packageName: String): Boolean = packageName == LAUNCHER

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

    private fun draft(mode: RuleMode = RuleMode.ASK, build: (GuardRule) -> GuardRule = { it }): GuardRule =
        build(
            createDefaultRule("r1", "dev", clock.now()).copy(
                name = "短视频",
                mode = mode,
                targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频")),
            ),
        )

    private fun addRule(mode: RuleMode = RuleMode.ASK, build: (GuardRule) -> GuardRule = { it }): GuardRule = runBlocking {
        val r = engine.saveRule(draft(mode, build))
        assertTrue("保存规则: $r", r is SaveRuleResult.Ok)
        (r as SaveRuleResult.Ok).rule
    }

    private fun state() = engine.state.value!!

    @Test
    fun 没有规则时打开应用无反应() = runBlocking {
        engine.onForeground(APP)
        assertEquals(0, platform.count("gate"))
        assertEquals(0, platform.count("blocked"))
    }

    @Test
    fun 受控应用打开时弹出守门页并放行后不再重复() = runBlocking {
        addRule()
        engine.onForeground(APP)
        assertEquals(listOf("gate:r1:$APP:-"), platform.calls.filter { it.startsWith("gate") })

        val open = engine.gateOpen("r1")
        assertTrue(open is GateOpenResult.Gate)
        assertEquals(CmdResult.Ok(), engine.startTime("r1", 15))
        platform.clear()

        engine.onForeground(APP)
        assertEquals(0, platform.count("gate"))
        assertNotNull(state().runtime["r1"]?.session)
        assertTrue(engine.gateOpen("r1") is GateOpenResult.Allow)
    }

    @Test
    fun 一条规则管多个应用时守门页显示实际打开的应用名() = runBlocking {
        val news = "com.example.news"
        addRule(RuleMode.GOAL) {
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
        addRule(RuleMode.GOAL) {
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
        addRule(RuleMode.TIME)
        engine.startTime("r1", 15)
        val session = state().runtime["r1"]?.session
        assertEquals(APP, session?.targetValue)
        assertEquals("视频", session?.targetLabel)
    }

    @Test
    fun 多个应用的规则不传包名时不猜应用() = runBlocking {
        addRule(RuleMode.TIME) {
            it.copy(targets = listOf(GuardTarget(TargetKind.ANDROID, APP, "视频"), GuardTarget(TargetKind.ANDROID, "com.example.news", "资讯")))
        }
        engine.startTime("r1", 15)
        val session = state().runtime["r1"]?.session
        assertNull(session?.targetValue)
        assertNull(session?.targetLabel)
    }

    @Test
    fun 紧急解锁产生的会话也记录应用() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(strictness = Strictness.RELAXED) }
        engine.onForeground(APP)
        engine.startTime("r1", 15)
        clock.advanceMin(15)
        engine.tick()
        assertEquals(CmdResult.Ok(), engine.emergencyUnlock("r1", APP))
        val session = state().runtime["r1"]?.session
        assertEquals(APP, session?.targetValue)
        assertEquals("视频", session?.targetLabel)
    }

    @Test
    fun 非法参数被拒绝并带错误码() = runBlocking {
        addRule(RuleMode.ASK)
        assertEquals(CmdResult.Fail("invalid_duration"), engine.startTime("r1", 7))
        assertEquals(CmdResult.Fail("goal_too_short"), engine.startGoal("r1", "短", 10))
        assertEquals(CmdResult.Fail("invalid_interval"), engine.startGoal("r1", "写完周报初稿", 7))
        assertEquals(CmdResult.Fail("not_found"), engine.startTime("nope", 5))
        assertEquals(CmdResult.Fail("no_prompt"), engine.answer("r1", CheckInAnswer.DONE))
    }

    @Test
    fun 时间到期后拦截并锁定_锁定期内再打开仍被拦截() = runBlocking {
        addRule(RuleMode.TIME)
        engine.onForeground(APP)
        engine.startTime("r1", 15)
        platform.clear()

        clock.advanceMin(15)
        engine.tick()
        assertEquals(listOf("blocked:r1:$APP"), platform.calls.filter { it.startsWith("blocked") })
        assertNull(state().runtime["r1"]?.session)
        assertNotNull(state().runtime["r1"]?.lockedUntil)
        assertEquals(SessionStatus.EXPIRED, state().sessions.single().status)

        // 锁定期内重新打开
        engine.onForeground(LAUNCHER)
        platform.clear()
        engine.onForeground(APP)
        assertEquals(1, platform.count("blocked"))
        assertEquals(0, platform.count("gate"))

        // 锁定结束后重新守门
        clock.advanceMin(31)
        engine.tick()
        platform.clear()
        engine.onForeground(LAUNCHER)
        engine.onForeground(APP)
        assertEquals(1, platform.count("gate"))
    }

    @Test
    fun 离开期间时间暂停_切回来接着算_不会在后台到期() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(graceLeaveSec = 1800) }
        engine.onForeground(APP)
        engine.startTime("r1", 5)
        clock.advanceMin(2)

        // 切到别的应用待了 10 分钟,远超 5 分钟时长,但这段时间不算
        engine.onForeground(LAUNCHER)
        platform.clear()
        clock.advanceMin(10)
        engine.tick()
        assertEquals(0, platform.count("blocked"))
        assertNotNull(state().runtime["r1"]?.session)
        assertNull(state().runtime["r1"]?.lockedUntil)

        // 切回来:还剩 3 分钟,不是已经到期
        engine.onForeground(APP)
        assertEquals(0, platform.count("blocked"))
        val s = state().runtime["r1"]!!.session!!
        assertNull(s.leftAt)
        assertEquals(clock.current + 3 * MINUTE_MS, s.deadlineAt)

        clock.advanceMin(2)
        engine.tick()
        assertEquals(0, platform.count("blocked"))
        clock.advanceMin(1)
        engine.tick()
        assertEquals(listOf("blocked:r1:$APP"), platform.calls.filter { it.startsWith("blocked") })
        assertEquals(SessionStatus.EXPIRED, state().sessions.single().status)
    }

    @Test
    fun 离开超过宽限期会话以完成收场_不锁定() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(graceLeaveSec = 60) }
        engine.onForeground(APP)
        engine.startTime("r1", 5)
        engine.onForeground(LAUNCHER)
        platform.clear()
        clock.advanceMin(5)
        engine.tick()
        assertEquals(0, platform.count("blocked"))
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        assertNull(state().runtime["r1"]?.lockedUntil)
    }

    @Test
    fun 锁屏期间时间暂停_解锁后继续() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(graceLeaveSec = 1800) }
        engine.onForeground(APP)
        engine.startTime("r1", 10)
        clock.advanceMin(4)

        engine.onScreen(false)
        assertNull(engine.foreground.value)
        assertNotNull(state().runtime["r1"]?.session?.leftAt)
        platform.clear()
        clock.advanceMin(20)
        engine.tick()
        assertEquals(0, platform.count("blocked"))
        assertNotNull(state().runtime["r1"]?.session)

        // 解锁后目标还在前台:接着用,还剩 6 分钟,不会弹守门页
        engine.onScreen(true)
        assertEquals(APP, engine.foreground.value)
        assertEquals(0, platform.count("gate"))
        assertEquals(0, platform.count("blocked"))
        val s = state().runtime["r1"]!!.session!!
        assertNull(s.leftAt)
        assertEquals(clock.current + 6 * MINUTE_MS, s.deadlineAt)
    }

    @Test
    fun 锁屏超过宽限期会话结束_解锁后重新守门() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(graceLeaveSec = 60) }
        engine.onForeground(APP)
        engine.startTime("r1", 10)
        engine.onScreen(false)
        clock.advanceMin(5)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)

        platform.clear()
        engine.onScreen(true)
        assertEquals(listOf("gate:r1:$APP:-"), platform.calls.filter { it.startsWith("gate") })
    }

    @Test
    fun 锁屏时目标在前台没有会话_解锁后弹守门页() = runBlocking {
        addRule(RuleMode.TIME)
        engine.onForeground(APP)
        platform.clear()
        engine.onScreen(false)
        assertEquals(0, platform.count("gate"))
        engine.onScreen(true)
        assertEquals(1, platform.count("gate"))
    }

    @Test
    fun 锁屏期间的前台事件只记录_解锁后按最新前台处理() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(graceLeaveSec = 1800) }
        engine.onForeground(APP)
        engine.startTime("r1", 10)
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
        addRule(RuleMode.GOAL) { it.copy(graceLeaveSec = 3600) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(2)
        engine.onScreen(false)
        platform.clear()

        // 锁屏 10 分钟,远超 5 分钟的询问间隔,但这段时间不算使用时间,不会询问也不会发通知
        clock.advanceMin(10)
        engine.tick()
        assertEquals(0, platform.count("notify"))
        assertNull(state().runtime["r1"]?.session?.awaitingAnswerSince)

        // 解锁后还剩 3 分钟
        engine.onScreen(true)
        val s = state().runtime["r1"]!!.session!!
        assertNull(s.leftAt)
        assertEquals(10 * MINUTE_MS, s.awayMs)
        assertEquals(clock.current + 3 * MINUTE_MS, s.nextCheckInAt)

        clock.advanceMin(3)
        engine.tick()
        assertNotNull(state().runtime["r1"]?.session?.awaitingAnswerSince)
    }

    @Test
    fun 切走期间目标会话不询问_超过宽限期按放弃结束_使用时长不含离开() = runBlocking {
        addRule(RuleMode.GOAL) { it.copy(graceLeaveSec = 600) }
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(2)
        engine.onForeground(LAUNCHER)
        platform.clear()
        clock.advanceMin(5)
        engine.tick()
        assertEquals(0, platform.count("notify"))
        assertNotNull(state().runtime["r1"]?.session)

        // 回来接着用,又切走超过宽限期
        engine.onForeground(APP)
        clock.advanceMin(1)
        engine.onForeground(LAUNCHER)
        clock.advanceMin(11)
        engine.tick()
        val ended = state().sessions.single()
        assertEquals(SessionStatus.ENDED, ended.status)
        assertEquals(5 * MINUTE_MS, ended.awayMs)
        // 实际用了 2 + 1 = 3 分钟
        assertEquals(3 * MINUTE_MS, app.focusgate.core.usedMs(ended, clock.current))
    }

    @Test
    fun 离开宽限期内返回会话保留_超过宽限期结束() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(graceLeaveSec = 60) }
        engine.onForeground(APP)
        engine.startTime("r1", 30)

        engine.onForeground(LAUNCHER)
        assertNotNull(state().runtime["r1"]?.session?.leftAt)
        val deadline = state().runtime["r1"]!!.session!!.deadlineAt!!
        clock.advanceSec(30)
        engine.onForeground(APP)
        assertNull(state().runtime["r1"]?.session?.leftAt)
        // 离开的 30 秒不算使用时间
        assertEquals(deadline + 30_000, state().runtime["r1"]?.session?.deadlineAt)
        assertEquals(0, state().sessions.size)

        engine.onForeground(LAUNCHER)
        clock.advanceSec(61)
        engine.tick()
        assertNull(state().runtime["r1"]?.session)
        val ended = state().sessions.single()
        assertEquals(SessionStatus.ENDED, ended.status)
        // 离开的 30 秒记入离开累计,结束时刻取离开那一刻,使用时长不含宽限期
        assertEquals(30_000L, ended.awayMs)
        assertEquals(ended.leftAt, ended.endedAt)
    }

    @Test
    fun 目标会话到点询问_浮层可用时不发通知() = runBlocking {
        addRule(RuleMode.GOAL)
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
        addRule(RuleMode.GOAL)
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
        addRule(RuleMode.GOAL)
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
        addRule(RuleMode.GOAL)
        engine.onForeground(APP)
        engine.startGoal("r1", "写完周报初稿", 5)
        clock.advanceMin(5)
        engine.tick()
        platform.clear()

        assertEquals(CmdResult.Ok(), engine.answer("r1", CheckInAnswer.DONE))
        assertEquals(SessionStatus.ENDED, state().sessions.single().status)
        assertEquals(1, state().sessions.single().checkIns.size)
        assertTrue(platform.calls.contains("gate:r1:$APP:ENDED"))
        assertTrue(platform.calls.contains("cancel:r1"))
    }

    @Test
    fun 连续还没完成触发建议离开_结束并离开回桌面() = runBlocking {
        addRule(RuleMode.GOAL) { it.copy(maxNotDoneCount = 2) }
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
    fun 紧急解锁放行五分钟_次数用完被拒绝() = runBlocking {
        addRule(RuleMode.TIME)
        engine.onForeground(APP)
        engine.startTime("r1", 5)
        clock.advanceMin(5)
        engine.tick()
        assertEquals(CmdResult.Ok(), engine.emergencyUnlock("r1"))
        assertEquals(5L * MINUTE_MS, state().runtime["r1"]!!.session!!.deadlineAt!! - state().runtime["r1"]!!.session!!.startedAt)
        clock.advanceMin(5)
        engine.tick()
        // friction 每天 1 次,已用完
        assertEquals(CmdResult.Fail("emergency_limit"), engine.emergencyUnlock("r1"))
    }

    @Test
    fun 严格模式不允许紧急解锁() = runBlocking {
        addRule(RuleMode.TIME) { it.copy(strictness = Strictness.NONE) }
        engine.onForeground(APP)
        engine.startTime("r1", 5)
        clock.advanceMin(5)
        engine.tick()
        assertEquals(CmdResult.Fail("emergency_not_allowed"), engine.emergencyUnlock("r1"))
        val info = engine.blockedInfo("r1")!!
        assertEquals(0, info.emergencyLeft)
        assertNotNull(info.lockedUntil)
        assertEquals(SessionStatus.EXPIRED, info.last?.status)
    }

    @Test
    fun 放宽改动立即生效() = runBlocking {
        addRule()
        val loosened = engine.saveRule(draft { it.copy(lockoutMin = 5) }) as SaveRuleResult.Ok
        assertEquals(5, loosened.rule.lockoutMin)
        assertEquals(5, state().rules.single().lockoutMin)
        assertNull(platform.wake)
    }

    @Test
    fun 收紧立即生效() = runBlocking {
        addRule()
        val r = engine.saveRule(draft { it.copy(lockoutMin = 60) }) as SaveRuleResult.Ok
        assertEquals(60, r.rule.lockoutMin)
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
    }

    @Test
    fun 禁用规则立即生效并结束进行中的会话() = runBlocking {
        addRule(RuleMode.TIME)
        engine.onForeground(APP)
        engine.startTime("r1", 15)
        engine.saveRule(draft(RuleMode.TIME) { it.copy(enabled = false) })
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
        addRule(RuleMode.TIME)
        engine.onForeground(APP)
        engine.startTime("r1", 15)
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
        assertEquals(1, platform2.count("blocked"))
    }

    @Test
    fun 导出再导入互通() = runBlocking {
        addRule(RuleMode.TIME)
        engine.onForeground(APP)
        engine.startTime("r1", 5)
        clock.advanceMin(5)
        engine.tick()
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
        addRule(RuleMode.TIME) {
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
        addRule(RuleMode.TIME)
        val exported = engine.exportData()
        val badRange = exported.replace("\"lockoutMin\": 30", "\"lockoutMin\": -1")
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
        // 旧版本导出的冷静期字段被忽略,待生效的改动不会被应用
        assertEquals(30, rule.lockoutMin)
        // web 目标不参与 Android 前台匹配
        engine.onForeground("youtube.com")
        assertEquals(0, platform.count("gate"))
    }

    @Test
    fun 旧版本的已完成和已放弃状态导入后都按自己结束处理() = runBlocking {
        // 时间戳要在历史保留期内,否则会被清理掉
        val t = clock.now()
        fun old(id: String, status: String) =
            """{"id":"$id","ruleId":"r1","mode":"goal","startedAt":${t - 2},"endedAt":${t - 1},"checkIns":[],"status":"$status",""" +
                """"deviceId":"chrome-1","schemaVersion":1,"updatedAt":$t,"deleted":false}"""
        val json = """{"version":1,"exportedAt":5,"rules":[],"sessions":[${old("s1", "completed")},${old("s2", "abandoned")},${old("s3", "expired")}]}"""
        assertEquals(ImportResult.Ok(0, 3), engine.importData(json))
        assertEquals(
            listOf(SessionStatus.ENDED, SessionStatus.ENDED, SessionStatus.EXPIRED),
            state().sessions.sortedBy { it.id }.map { it.status },
        )
        // 导出时只写新的状态名
        val exported = engine.exportData()
        assertTrue(exported.contains("\"status\": \"ended\""))
        assertFalse(exported.contains("completed") || exported.contains("abandoned"))
    }

    @Test
    fun 受保护的应用不会被守门() = runBlocking {
        addRule(RuleMode.ASK) { it.copy(targets = it.targets + GuardTarget(TargetKind.ANDROID, LAUNCHER, "桌面")) }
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
