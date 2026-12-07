package app.focusgate.engine

import app.focusgate.core.AWAY_CLOSE_GRACE_MS
import app.focusgate.core.AllowEffect
import app.focusgate.core.AnswerEvent
import app.focusgate.core.BlockEffect
import app.focusgate.core.BlockReason
import app.focusgate.core.CheckInAnswer
import app.focusgate.core.DAY_MS
import app.focusgate.core.EmergencyUnlockEvent
import app.focusgate.core.FinishAnswer
import app.focusgate.core.FinishEvent
import app.focusgate.core.FocusJson
import app.focusgate.core.FocusJsonPretty
import app.focusgate.core.FsmContext
import app.focusgate.core.FsmEffect
import app.focusgate.core.FsmEvent
import app.focusgate.core.FsmResult
import app.focusgate.core.GOAL_MIN_LENGTH
import app.focusgate.core.GateEffect
import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.LeaveEvent
import app.focusgate.core.OpenEvent
import app.focusgate.core.PromptCheckInEffect
import app.focusgate.core.RejectedEffect
import app.focusgate.core.ReturnEvent
import app.focusgate.core.RuleRuntime
import app.focusgate.core.Session
import app.focusgate.core.SessionEndedEffect
import app.focusgate.core.SessionStatus
import app.focusgate.core.Settings
import app.focusgate.core.StartGoalEvent
import app.focusgate.core.StartTimeEvent
import app.focusgate.core.SuggestLeaveEffect
import app.focusgate.core.TargetKind
import app.focusgate.core.TickEvent
import app.focusgate.core.allowedCheckInOptions
import app.focusgate.core.createDefaultSettings
import app.focusgate.core.emergencyLimitPerDay
import app.focusgate.core.isActiveRule
import app.focusgate.core.localDayKey
import app.focusgate.core.mergeRules
import app.focusgate.core.mergeSessions
import app.focusgate.core.mergeSettings
import app.focusgate.core.nextWakeAt
import app.focusgate.core.resolveRuleForPackage
import app.focusgate.core.step
import app.focusgate.core.usedMs
import app.focusgate.data.AppState
import app.focusgate.data.ExportPayload
import app.focusgate.data.StateStore
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerializationException
import java.util.UUID

/** 历史会话保留天数与条数上限 */
private const val HISTORY_DAYS = 90
private const val HISTORY_MAX = 3000
private const val MIN_WAKE_DELAY_MS = 1000L

/** 一次串行操作的工作区:对状态的修改先发生在这里的副本上,提交时一次性落盘并发布 */
private class Work(initial: AppState, val now: Long) {
    var rules: MutableList<GuardRule> = initial.rules.toMutableList()
    val runtime: MutableMap<String, RuleRuntime> = initial.runtime.toMutableMap()
    var sessions: MutableList<Session> = initial.sessions.toMutableList()
    var settings: Settings = initial.settings
    val deviceId: String = initial.deviceId
    var dirty = false

    /** 状态落盘之后再执行的副作用(启动界面、发通知等) */
    val after = mutableListOf<() -> Unit>()

    /** 本次命令结束会话后,是回到桌面而不是重新显示守门页 */
    var goHomeOnEnd = false

    /** 本次操作里已登记过拦截页的规则,避免“刚到期”和“锁定期内打开”各弹一次 */
    val blockQueued = mutableSetOf<String>()

    fun toState() = AppState(rules.toList(), runtime.toMap(), sessions.toList(), settings, deviceId)
}

/**
 * 引擎:把纯函数的状态机接到存储和 Android 平台上,与 Chrome 端 engine.ts 对应。
 * 所有操作串行执行(读取内存缓存 -> 结算到期事件 -> 修改 -> 落盘 -> 重设唤醒 -> 副作用),
 * 进程被杀重启后重新创建引擎即可恢复,不依赖任何内存状态。
 *
 * store: 持久化存储
 * clock: 时钟
 * platform: 平台适配
 * newId: 生成唯一标识
 * io: 执行存储读写的调度器
 * onError: 副作用执行失败时的回调,副作用失败不影响状态
 */
class Engine(
    private val store: StateStore,
    private val clock: Clock,
    private val platform: Platform,
    private val newId: () -> String = { UUID.randomUUID().toString() },
    private val io: CoroutineDispatcher = Dispatchers.IO,
    private val onError: (Throwable) -> Unit = {},
) {
    private val mutex = Mutex()
    private var cache: AppState? = null
    private var needsInitialSave = false
    private var wakeKnown = false
    private var lastWake: Long? = null

    private val _state = MutableStateFlow<AppState?>(null)

    /** 最近一次提交后的完整状态,尚未加载时为空 */
    val state: StateFlow<AppState?> = _state.asStateFlow()

    private val _foreground = MutableStateFlow<String?>(null)

    /** 当前前台应用的包名(已过滤掉输入法等临时窗口),屏幕熄灭或停在锁屏界面时为空,未知为空 */
    val foreground: StateFlow<String?> = _foreground.asStateFlow()

    /** 检测器最近一次报告的前台应用,不论屏幕状态;屏幕解锁后用它恢复“回到目标” */
    private var lastForeground: String? = null

    /** 用户是否正在使用设备:屏幕亮着并且已解锁。熄灭或锁屏期间,受控应用视为不在使用 */
    private var screenPresent = true

    // ---------------------------------------------------------------- 读取与生命周期

    /** 启动或唤醒时调用:加载状态,结算到期事件并重设唤醒 */
    suspend fun start() {
        serial { }
    }

    /** 定时唤醒:serial 的前置结算已经处理了所有到期事件 */
    suspend fun tick() {
        serial { }
    }

    /** 清空所有数据(仅调试用) */
    suspend fun resetAll() {
        mutex.withLock {
            withContext(io) {
                val deviceId = newId()
                val fresh = AppState(settings = createDefaultSettings(deviceId, clock.now()), deviceId = deviceId)
                store.save(fresh)
                cache = fresh
                _state.value = fresh
                needsInitialSave = false
                lastWake = null
                wakeKnown = false
                platform.scheduleWake(null)
            }
        }
    }

    // ---------------------------------------------------------------- 前台应用变化

    /**
     * 前台应用变化:同步“离开 / 返回”事件,命中受控应用时对规则执行 open 并按结果显示守门页或拦截页。
     * packageName 是已经过滤掉临时窗口的前台包名,受保护的应用(桌面、设置、本应用)也要传入,它们意味着“离开”。
     */
    suspend fun onForeground(packageName: String) {
        serial { w ->
            lastForeground = packageName
            syncPresence(w)
        }
    }

    /**
     * 屏幕状态变化。present 为真表示屏幕亮着并且已解锁。
     * 熄灭或锁屏等同于离开受控应用:时间控制的计时暂停,不会在锁屏期间用完;解锁后回到目标则继续计时。
     */
    suspend fun onScreen(present: Boolean) {
        serial { w ->
            screenPresent = present
            syncPresence(w)
        }
    }

    /**
     * 按“屏幕是否在用 + 最近的前台应用”同步所有规则的离开 / 返回,并在需要时显示守门页或拦截页。
     * 离开分两种:屏幕熄灭、锁屏、回到桌面算“收起”,连续超过 [AWAY_CLOSE_GRACE_MS] 没回来会话就结束;
     * 切到别的应用只算后台,会话暂停并一直保留。
     */
    private fun syncPresence(w: Work) {
        val packageName = if (screenPresent) lastForeground else null
        _foreground.value = packageName
        val matched = when {
            packageName == null || platform.isProtected(packageName) -> null
            else -> resolveRuleForPackage(w.rules, packageName)
        }
        // 是否处于“收起”;屏幕亮着但前台还不知道时无法判定,保持原状
        val latest = lastForeground
        val closed: Boolean? = when {
            !screenPresent -> true
            latest == null -> null
            else -> platform.isHome(latest)
        }

        for (rule in w.rules.toList()) {
            val s = w.runtime[rule.id]?.session
            if (!isActiveRule(rule) || s == null || s.status != SessionStatus.ACTIVE) continue
            val present = matched?.id == rule.id
            if (present) {
                if (s.leftAt != null) stepRule(w, rule, ReturnEvent(w.now))
            } else if (s.leftAt == null) {
                stepRule(w, rule, LeaveEvent(w.now, closed = closed == true))
            } else if (closed != null && closed != (s.closedAt != null)) {
                // 已经离开:后台与收起之间切换,收起的起点重新计
                stepRule(w, rule, LeaveEvent(w.now, closed = closed))
            }
        }

        if (matched != null && packageName != null) {
            val res = stepRule(w, matched, OpenEvent(w.now))
            when (res.effects.lastOrNull()) {
                is GateEffect -> w.after += { platform.launchGate(matched.id, packageName, null) }
                is BlockEffect -> if (w.blockQueued.add(matched.id)) {
                    w.after += { platform.launchBlocked(matched.id, packageName) }
                }
                else -> Unit
            }
        }
    }

    // ---------------------------------------------------------------- 守门页与拦截页

    /**
     * 守门页打开时调用:对规则执行一次 open 事件并告知该怎么处理。
     * packageName 是这次实际打开的应用,一条规则管多个应用时用它显示正确的应用名
     */
    suspend fun gateOpen(ruleId: String, packageName: String? = null): GateOpenResult = serial { w ->
        val rule = activeRule(w, ruleId) ?: return@serial GateOpenResult.None
        val res = stepRule(w, rule, OpenEvent(w.now))
        when (res.effects.lastOrNull()) {
            is BlockEffect -> GateOpenResult.Block(res.runtime.lockedUntil ?: w.now)
            is AllowEffect -> GateOpenResult.Allow
            else -> GateOpenResult.Gate(gateInfo(w, rule, packageName))
        }
    }

    /** 拦截页需要的信息 */
    suspend fun blockedInfo(ruleId: String): BlockedInfo? = serial { w ->
        val rule = w.rules.firstOrNull { it.id == ruleId && !it.deleted } ?: return@serial null
        val rt = w.runtime[ruleId]
        val lockedUntil = rt?.lockedUntil?.takeIf { it > w.now }
        val today = localDayKey(w.now, clock.tzOffsetMin())
        val used = if (rt?.emergencyDay == today) rt.emergencyUsed ?: 0 else 0
        val last = w.sessions.filter { it.ruleId == ruleId }.maxByOrNull { it.endedAt ?: it.startedAt }
        BlockedInfo(
            ruleName = rule.name,
            lockedUntil = lockedUntil,
            strictness = rule.strictness,
            emergencyLeft = maxOf(0, emergencyLimitPerDay(rule.strictness) - used),
            last = last?.let { LastSession(it.mode, it.goalText, it.status, it.startedAt, it.endedAt) },
        )
    }

    // ---------------------------------------------------------------- 会话命令

    /** packageName 是这次实际打开的应用,会话里记下它,统计按应用名展示 */
    suspend fun startTime(ruleId: String, durationMin: Int, packageName: String? = null): CmdResult =
        command(ruleId) { w, rule ->
            val target = androidTargetOf(rule, packageName)
            stepRule(w, rule, StartTimeEvent(w.now, newId(), durationMin, target?.value, target?.label ?: target?.value))
        }

    suspend fun startGoal(ruleId: String, goalText: String, intervalMin: Int, packageName: String? = null): CmdResult =
        command(ruleId) { w, rule ->
            val target = androidTargetOf(rule, packageName)
            stepRule(w, rule, StartGoalEvent(w.now, newId(), goalText, intervalMin, target?.value, target?.label ?: target?.value))
        }

    suspend fun answer(ruleId: String, answer: CheckInAnswer): CmdResult =
        command(ruleId) { w, rule -> stepRule(w, rule, AnswerEvent(w.now, answer)) }

    /** leave 为真时结束后回到桌面(“结束并离开”),否则重新显示守门页 */
    suspend fun finish(ruleId: String, answer: FinishAnswer, leave: Boolean = false): CmdResult =
        command(ruleId) { w, rule ->
            w.goHomeOnEnd = leave
            stepRule(w, rule, FinishEvent(w.now, answer))
        }

    suspend fun emergencyUnlock(ruleId: String, packageName: String? = null): CmdResult =
        command(ruleId) { w, rule ->
            val target = androidTargetOf(rule, packageName)
            stepRule(w, rule, EmergencyUnlockEvent(w.now, newId(), target?.value, target?.label ?: target?.value))
        }

    // ---------------------------------------------------------------- 配置命令

    suspend fun saveRule(draft: GuardRule): SaveRuleResult = serial { w ->
        when (val v = validateRuleDraft(draft, w.rules)) {
            is ValidateResult.Fail -> SaveRuleResult.Fail(v.error, v.detail)
            is ValidateResult.Ok -> {
                val current = w.rules.firstOrNull { it.id == v.rule.id }
                val edited = v.rule.copy(updatedAt = w.now, deviceId = w.deviceId)
                // 没有任何实际变化时保留原样,避免无意义地刷新 updatedAt
                val unchanged = current != null && edited.copy(updatedAt = current.updatedAt, deviceId = current.deviceId) == current
                val saved = current.takeIf { unchanged } ?: edited
                if (current != null) {
                    w.rules = w.rules.map { if (it.id == saved.id) saved else it }.toMutableList()
                } else {
                    w.rules.add(saved)
                }
                if (!unchanged) w.dirty = true
                // 修改立即生效:规则被停用或删除时,结束它的进行中会话并撤销拦截
                reconcileRuntime(w)
                SaveRuleResult.Ok(saved)
            }
        }
    }

    suspend fun saveSettings(draft: Settings): SaveSettingsResult = serial { w ->
        var next = w.settings
        if (draft.notificationsEnabled != next.notificationsEnabled) {
            next = next.copy(notificationsEnabled = draft.notificationsEnabled, updatedAt = w.now, deviceId = w.deviceId)
            w.settings = next
            w.dirty = true
        }
        SaveSettingsResult.Ok(next)
    }

    suspend fun exportData(): String = serial { w ->
        // iOS 与鸿蒙的目标为仅本设备不透明 token,导出时过滤掉
        val rules = w.rules.map { rule ->
            rule.copy(targets = rule.targets.filter { it.kind != TargetKind.IOS && it.kind != TargetKind.HARMONY })
        }
        val payload = ExportPayload(
            version = 1,
            exportedAt = w.now,
            rules = rules,
            sessions = w.sessions.toList(),
            settings = w.settings,
        )
        FocusJsonPretty.encodeToString(ExportPayload.serializer(), payload)
    }

    suspend fun importData(json: String): ImportResult = serial { w ->
        val data = try {
            FocusJson.decodeFromString(ExportPayload.serializer(), json)
        } catch (e: SerializationException) {
            return@serial ImportResult.Fail("invalid_json")
        } catch (e: IllegalArgumentException) {
            return@serial ImportResult.Fail("invalid_json")
        }
        if (!isValidImportPayload(data)) return@serial ImportResult.Fail("invalid_json")

        w.rules = mergeRules(w.rules, data.rules).toMutableList()
        w.sessions = mergeSessions(w.sessions, data.sessions).toMutableList()
        data.settings?.let { w.settings = mergeSettings(w.settings, it) }
        w.dirty = true
        reconcileRuntime(w)
        ImportResult.Ok(data.rules.size, data.sessions.size)
    }

    // ---------------------------------------------------------------- 内部:串行执行

    private suspend fun <T> serial(fn: (Work) -> T): T = mutex.withLock {
        withContext(io) {
            val now = clock.now()
            val w = Work(load(now), now)
            if (needsInitialSave) w.dirty = true
            settleAll(w)
            val result = fn(w)
            commit(w)
            result
        }
    }

    private fun load(now: Long): AppState {
        cache?.let { return it }
        val loaded = store.load()
        if (loaded != null) {
            cache = loaded
            return loaded
        }
        val deviceId = newId()
        needsInitialSave = true
        val fresh = AppState(settings = createDefaultSettings(deviceId, now), deviceId = deviceId)
        cache = fresh
        return fresh
    }

    /** 对规则执行一个命令,把 rejected 效果转换成失败结果 */
    private suspend fun command(ruleId: String, fn: (Work, GuardRule) -> FsmResult): CmdResult = serial { w ->
        val rule = activeRule(w, ruleId) ?: return@serial CmdResult.Fail("not_found")
        val res = fn(w, rule)
        val rejected = res.effects.filterIsInstance<RejectedEffect>().firstOrNull()
        if (rejected != null) {
            CmdResult.Fail(rejected.reason.code)
        } else {
            CmdResult.Ok(suggestLeave = res.effects.any { it is SuggestLeaveEffect })
        }
    }

    /**
     * 这次实际打开的应用对应规则里的哪个目标;包名没传或不在规则里时返回空。
     * 只有一个应用的规则,没传包名也能确定是它
     */
    private fun androidTargetOf(rule: GuardRule, packageName: String?): GuardTarget? {
        val android = rule.targets.filter { it.kind == TargetKind.ANDROID }
        return android.firstOrNull { it.value == packageName } ?: if (packageName == null) android.singleOrNull() else null
    }

    private fun activeRule(w: Work, ruleId: String): GuardRule? =
        w.rules.firstOrNull { it.id == ruleId && isActiveRule(it) }

    private fun ctx(w: Work) = FsmContext(w.deviceId, clock.tzOffsetMin(), closedGraceMs = AWAY_CLOSE_GRACE_MS)

    /** 规则被禁用、删除或不存在时,结束它的进行中会话并清除运行态 */
    private fun reconcileRuntime(w: Work) {
        for (ruleId in w.runtime.keys.toList()) {
            val rule = w.rules.firstOrNull { it.id == ruleId }
            if (rule != null && isActiveRule(rule)) continue
            val s = w.runtime[ruleId]?.session
            if (s != null && s.status == SessionStatus.ACTIVE) {
                w.sessions.add(
                    s.copy(
                        awaitingAnswerSince = null,
                        closedAt = null,
                        status = SessionStatus.ENDED,
                        endedAt = w.now,
                        updatedAt = w.now,
                        deviceId = w.deviceId,
                    ),
                )
            }
            w.runtime.remove(ruleId)
            w.after += { platform.cancelCheckIn(ruleId) }
            w.dirty = true
        }
    }

    /** 把截至当前已经发生的时间相关转移补上 */
    private fun settleAll(w: Work) {
        for (rule in w.rules.toList()) {
            if (!isActiveRule(rule) || !w.runtime.containsKey(rule.id)) continue
            stepRule(w, rule, TickEvent(w.now))
        }
    }

    /** 对规则执行状态机事件,保存运行态并登记效果的后续处理 */
    private fun stepRule(w: Work, rule: GuardRule, event: FsmEvent): FsmResult {
        val prev = w.runtime[rule.id] ?: RuleRuntime(rule.id)
        val res = step(prev, rule, event, ctx(w))
        val rt = res.runtime
        val keep = rt.session != null || rt.lockedUntil != null || !rt.emergencyDay.isNullOrEmpty()
        if (keep) {
            if (prev != rt) {
                w.runtime[rule.id] = rt
                w.dirty = true
            }
        } else if (w.runtime.containsKey(rule.id)) {
            w.runtime.remove(rule.id)
            w.dirty = true
        }
        queueEffects(w, rule, event, res.effects)
        return res
    }

    private fun queueEffects(w: Work, rule: GuardRule, event: FsmEvent, effects: List<FsmEffect>) {
        // 询问被回答后,不管是在浮层还是通知上回答的,残留的询问通知都要撤掉
        if (event is AnswerEvent && effects.none { it is RejectedEffect }) {
            w.after += { platform.cancelCheckIn(rule.id) }
        }
        for (e in effects) {
            when (e) {
                is SessionEndedEffect -> {
                    w.sessions.add(e.session)
                    w.dirty = true
                    w.after += { platform.cancelCheckIn(rule.id) }
                    // 用户在界面里主动结束(回答完成/放弃、主动结束)时,按需回桌面或重新显示守门页
                    if (event is AnswerEvent || event is FinishEvent) {
                        val status = e.session.status
                        val home = w.goHomeOnEnd
                        w.after += {
                            val pkg = foregroundPackageOf(w.rules, rule)
                            if (home) platform.goHome() else if (pkg != null) platform.launchGate(rule.id, pkg, status)
                        }
                    }
                }
                is BlockEffect ->
                    if (e.reason == BlockReason.EXPIRED && w.blockQueued.add(rule.id)) {
                        w.after += {
                            foregroundPackageOf(w.rules, rule)?.let { platform.launchBlocked(rule.id, it) }
                        }
                    }
                is PromptCheckInEffect -> w.after += { deliverPrompt(w, rule) }
                else -> Unit
            }
        }
    }

    /** 当前前台应用如果属于该规则,返回其包名 */
    private fun foregroundPackageOf(rules: List<GuardRule>, rule: GuardRule): String? {
        val pkg = _foreground.value ?: return null
        if (platform.isProtected(pkg)) return null
        return if (resolveRuleForPackage(rules, pkg)?.id == rule.id) pkg else null
    }

    /** 目标询问:前台就是目标且浮层可用时由浮层显示(界面自己监听状态),否则发通知兜底 */
    private fun deliverPrompt(w: Work, rule: GuardRule) {
        val visible = foregroundPackageOf(w.rules, rule) != null && platform.overlayAvailable()
        if (!visible && w.settings.notificationsEnabled) {
            val goal = w.runtime[rule.id]?.session?.goalText
            platform.notifyCheckIn(rule.id, rule.name, goal)
        }
    }

    private fun gateInfo(w: Work, rule: GuardRule, packageName: String?): GateInfo {
        val tz = clock.tzOffsetMin()
        val today = localDayKey(w.now, tz)
        val todays = w.sessions.filter { it.ruleId == rule.id && localDayKey(it.startedAt, tz) == today }
        val ms = todays.sumOf { usedMs(it, w.now) }
        val android = rule.targets.filter { it.kind == TargetKind.ANDROID }
        // 一条规则可以管多个应用,显示这次实际打开的那个;找不到时退回第一个
        val opened = android.firstOrNull { it.value == packageName } ?: android.firstOrNull()
        return GateInfo(
            ruleName = rule.name,
            targetLabel = opened?.label ?: opened?.value ?: rule.name,
            mode = rule.mode,
            durationOptionsMin = rule.durationOptionsMin,
            defaultDurationMin = rule.defaultDurationMin,
            checkInOptionsMin = allowedCheckInOptions(rule),
            defaultCheckInMin = rule.checkInIntervalMin,
            goalMinLength = GOAL_MIN_LENGTH,
            todayCount = todays.size,
            todayMinutes = Math.round(ms / 60_000.0).toInt(),
        )
    }

    // ---------------------------------------------------------------- 内部:落盘与对账

    private fun computeWake(w: Work): Long? {
        val candidates = mutableListOf<Long>()
        for (rule in w.rules) {
            val rt = w.runtime[rule.id]
            if (rt != null && isActiveRule(rule)) {
                nextWakeAt(rt, rule, closedGraceMs = AWAY_CLOSE_GRACE_MS)?.let { candidates += it }
            }
        }
        val earliest = candidates.minOrNull() ?: return null
        return maxOf(earliest, w.now + MIN_WAKE_DELAY_MS)
    }

    private fun commit(w: Work) {
        val cutoff = w.now - HISTORY_DAYS * DAY_MS
        val before = w.sessions.size
        w.sessions = w.sessions.filter { (it.endedAt ?: it.startedAt) >= cutoff }.toMutableList()
        if (w.sessions.size > HISTORY_MAX) w.sessions = w.sessions.takeLast(HISTORY_MAX).toMutableList()
        if (w.sessions.size != before) w.dirty = true

        val next = w.toState()
        if (w.dirty) {
            store.save(next)
            needsInitialSave = false
        }
        cache = next
        _state.value = next

        val wake = computeWake(w)
        if (!wakeKnown || wake != lastWake) {
            platform.scheduleWake(wake)
            lastWake = wake
            wakeKnown = true
        }

        for (task in w.after) {
            try {
                task()
            } catch (e: Exception) {
                onError(e)
            }
        }
    }
}
