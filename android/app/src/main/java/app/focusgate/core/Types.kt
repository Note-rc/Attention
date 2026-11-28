package app.focusgate.core

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

// 数据模型,与 docs/spec/data-model.md 保持一致;字段名和取值与 Chrome 端的 JSON 完全相同。

/**
 * deviceId: 最后修改该实体的设备标识
 * schemaVersion: 数据结构版本,用于跨版本迁移(当前为 1)
 * updatedAt: 最后修改时间戳(毫秒),合并时取较新者,相同则比较 deviceId
 * deleted: 软删除标记(墓碑),删除后保留记录,避免同步时被旧数据复活
 */
interface SyncMeta {
    val deviceId: String
    val schemaVersion: Int
    val updatedAt: Long
    val deleted: Boolean
}

@Serializable
enum class TargetKind {
    @SerialName("web") WEB,
    @SerialName("android") ANDROID,
    @SerialName("ios") IOS,
    @SerialName("harmony") HARMONY,
}

/**
 * kind: 目标类型(web 域名 / android 包名 / ios 选择集 / harmony token)
 * value: 域名、包名,或系统不透明数据
 * label: 展示名称
 * pathPrefix: 仅 web 使用,限定路径前缀,如 /shorts
 * addedAt: 添加时间戳
 */
@Serializable
data class GuardTarget(
    val kind: TargetKind,
    val value: String,
    val label: String? = null,
    val pathPrefix: String? = null,
    val addedAt: Long = 0,
)

@Serializable
enum class RuleMode {
    @SerialName("time") TIME,
    @SerialName("goal") GOAL,
    @SerialName("ask") ASK,
}

@Serializable
enum class Strictness {
    @SerialName("none") NONE,
    @SerialName("friction") FRICTION,
    @SerialName("relaxed") RELAXED,
}

/**
 * name: 规则名称
 * targets: 受控目标列表
 * enabled: 是否启用
 * mode: 守门模式
 * defaultDurationMin: 时间控制默认时长(分钟)
 * durationOptionsMin: 时间控制可选时长档位(分钟)
 * lockoutMin: 超时后的锁定时长(分钟)
 * checkInIntervalMin: 计划目标询问间隔上限(分钟)
 * graceLeaveSec: 离开目标后会话保留的宽限秒数;离开期间会话暂停,回来接着算,超过才结束
 * maxNotDoneCount: 连续“还没完成”升级提醒的次数
 * strictness: 绕过强度
 * deleted: 软删除标记
 * 所有字段为空表示该字段不在补丁里;对应 TS 里的 Partial<GuardRule>,覆盖 GuardRule 中除同步元数据外所有可被放宽的字段
 */
@Serializable
data class RulePatch(
    val name: String? = null,
    val targets: List<GuardTarget>? = null,
    val enabled: Boolean? = null,
    val mode: RuleMode? = null,
    val defaultDurationMin: Int? = null,
    val durationOptionsMin: List<Int>? = null,
    val lockoutMin: Int? = null,
    val checkInIntervalMin: Int? = null,
    val graceLeaveSec: Int? = null,
    val maxNotDoneCount: Int? = null,
    val strictness: Strictness? = null,
    val deleted: Boolean? = null,
) {
    fun isEmpty(): Boolean = this == RulePatch()
}

/**
 * patch: 待生效的字段改动
 * effectiveAt: 生效时间戳
 */
@Serializable
data class PendingChange(
    val patch: RulePatch,
    val effectiveAt: Long,
)

/**
 * id: 规则唯一标识
 * name: 规则名称,如“短视频”“资讯”
 * targets: 受控目标列表,同一规则下的多个目标共用同一套设置
 * enabled: 是否启用
 * mode: 守门模式(time 时间控制 / goal 计划目标 / ask 每次询问)
 * defaultDurationMin: 时间控制守门页默认选中的时长(分钟),仅影响默认选项
 * durationOptionsMin: 时间控制可选的时长档位(分钟),最大值即时长上限
 * lockoutMin: 超时后的锁定时长(分钟),0 表示仅拦截当次
 * checkInIntervalMin: 计划目标询问间隔的上限(分钟),守门页只能选不大于它的档位
 * graceLeaveSec: 离开目标后会话保留的宽限秒数;离开期间会话暂停,回来接着算,超过才结束
 * maxNotDoneCount: 连续“还没完成”达到多少次后升级提醒
 * strictness: 绕过强度(none 无法绕过 / friction 摩擦解锁 / relaxed 宽松)
 * pendingChange: 待生效的放宽改动(收紧立即生效,放宽需等冷静期到 effectiveAt 才应用)
 */
@Serializable
data class GuardRule(
    val id: String,
    val name: String,
    val targets: List<GuardTarget> = emptyList(),
    val enabled: Boolean = true,
    val mode: RuleMode = RuleMode.ASK,
    val defaultDurationMin: Int = 15,
    val durationOptionsMin: List<Int> = listOf(5, 10, 15, 30),
    val lockoutMin: Int = 30,
    val checkInIntervalMin: Int = 15,
    val graceLeaveSec: Int = 60,
    val maxNotDoneCount: Int = 3,
    val strictness: Strictness = Strictness.FRICTION,
    val pendingChange: PendingChange? = null,
    override val deviceId: String,
    override val schemaVersion: Int = SCHEMA_VERSION,
    override val updatedAt: Long,
    override val deleted: Boolean = false,
) : SyncMeta

@Serializable
enum class CheckInAnswer {
    @SerialName("done") DONE,
    @SerialName("notYet") NOT_YET,
    @SerialName("giveUp") GIVE_UP,
}

/** 结束目标会话时的回答,只有完成和放弃两种 */
@Serializable
enum class FinishAnswer {
    @SerialName("done") DONE,
    @SerialName("giveUp") GIVE_UP,
}

@Serializable
enum class SessionStatus {
    @SerialName("active") ACTIVE,
    @SerialName("completed") COMPLETED,
    @SerialName("expired") EXPIRED,
    @SerialName("abandoned") ABANDONED,
}

@Serializable
enum class SessionMode {
    @SerialName("time") TIME,
    @SerialName("goal") GOAL,
}

/**
 * at: 回答时间戳
 * answer: 回答内容(done 完成 / notYet 还没 / giveUp 放弃)
 */
@Serializable
data class CheckInRecord(
    val at: Long,
    val answer: CheckInAnswer,
)

/**
 * id: 会话唯一标识
 * ruleId: 所属规则
 * mode: 本次会话模式
 * startedAt: 开始时间戳
 * endedAt: 结束时间戳(进行中为空)
 * deadlineAt: 时间控制的到期时间戳(目标模式为空);只在使用时流逝,离开期间暂停,返回时顺延
 * goalText: 本次目标文本
 * checkInIntervalMin: 当前询问间隔(分钟),升级提醒时会被缩短
 * nextCheckInAt: 下一次询问时间戳
 * awaitingAnswerSince: 已弹出询问、正在等待回答的起始时间戳,未询问时为空
 * leftAt: 用户离开目标的时间戳,在目标内时为空
 * awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉;从没离开过为空
 * emergency: 是否为紧急解锁产生的会话
 * checkIns: 询问记录(时间与回答)
 * status: 会话状态(active / completed / expired / abandoned)
 */
@Serializable
data class Session(
    val id: String,
    val ruleId: String,
    val mode: SessionMode,
    val startedAt: Long,
    val endedAt: Long? = null,
    val deadlineAt: Long? = null,
    val goalText: String? = null,
    val checkInIntervalMin: Int? = null,
    val nextCheckInAt: Long? = null,
    val awaitingAnswerSince: Long? = null,
    val leftAt: Long? = null,
    val awayMs: Long? = null,
    val emergency: Boolean? = null,
    val checkIns: List<CheckInRecord> = emptyList(),
    val status: SessionStatus = SessionStatus.ACTIVE,
    override val deviceId: String,
    override val schemaVersion: Int = SCHEMA_VERSION,
    override val updatedAt: Long,
    override val deleted: Boolean = false,
) : SyncMeta

/**
 * ruleId: 所属规则
 * session: 进行中的会话,没有则为空
 * lockedUntil: 锁定截止时间戳,未锁定为空
 * emergencyDay: 紧急解锁计数所属的本地日(YYYY-MM-DD)
 * emergencyUsed: 当日已用紧急解锁次数
 */
@Serializable
data class RuleRuntime(
    val ruleId: String,
    val session: Session? = null,
    val lockedUntil: Long? = null,
    val emergencyDay: String? = null,
    val emergencyUsed: Int? = null,
)

/**
 * value: 待生效的冷静期(分钟)
 * effectiveAt: 生效时间戳
 */
@Serializable
data class PendingCooldown(
    val value: Int,
    val effectiveAt: Long,
)

/**
 * cooldownMin: 放宽规则的冷静期(分钟),默认 10,0 表示不设冷静期
 * pendingCooldown: 待生效的冷静期缩短(缩短冷静期本身也属于放宽)
 * notificationsEnabled: 是否允许系统通知兜底
 */
@Serializable
data class Settings(
    val cooldownMin: Int = DEFAULT_COOLDOWN_MIN,
    val pendingCooldown: PendingCooldown? = null,
    val notificationsEnabled: Boolean = true,
    override val deviceId: String,
    override val schemaVersion: Int = SCHEMA_VERSION,
    override val updatedAt: Long,
    override val deleted: Boolean = false,
) : SyncMeta

// ---- 状态机的事件与效果 ----

/**
 * deviceId: 当前设备标识,写入新建会话的同步元数据
 * tzOffsetMin: 设备时区相对 UTC 的偏移分钟数(东八区为 480),用于计算本地日
 */
@Serializable
data class FsmContext(
    val deviceId: String,
    val tzOffsetMin: Int,
)

/** at: 事件发生的时间戳(毫秒) */
@Serializable
sealed interface FsmEvent {
    val at: Long
}

/** 命中受控目标 */
@Serializable
@SerialName("open")
data class OpenEvent(override val at: Long) : FsmEvent

/**
 * sessionId: 新会话 ID
 * durationMin: 选择的时长(分钟)
 */
@Serializable
@SerialName("startTime")
data class StartTimeEvent(
    override val at: Long,
    val sessionId: String,
    val durationMin: Int,
) : FsmEvent

/**
 * sessionId: 新会话 ID
 * goalText: 本次目标
 * intervalMin: 询问间隔(分钟)
 */
@Serializable
@SerialName("startGoal")
data class StartGoalEvent(
    override val at: Long,
    val sessionId: String,
    val goalText: String,
    val intervalMin: Int,
) : FsmEvent

/** 时间推进,只触发时间相关转移 */
@Serializable
@SerialName("tick")
data class TickEvent(override val at: Long) : FsmEvent

/** answer: 对询问的回答 */
@Serializable
@SerialName("answer")
data class AnswerEvent(
    override val at: Long,
    val answer: CheckInAnswer,
) : FsmEvent

/** answer: 主动结束目标会话的方式(完成 / 放弃) */
@Serializable
@SerialName("finish")
data class FinishEvent(
    override val at: Long,
    val answer: FinishAnswer,
) : FsmEvent

/** 用户离开目标 */
@Serializable
@SerialName("leave")
data class LeaveEvent(override val at: Long) : FsmEvent

/** 用户回到目标 */
@Serializable
@SerialName("return")
data class ReturnEvent(override val at: Long) : FsmEvent

/** sessionId: 紧急解锁产生的会话 ID */
@Serializable
@SerialName("emergencyUnlock")
data class EmergencyUnlockEvent(
    override val at: Long,
    val sessionId: String,
) : FsmEvent

/** code: 与 Chrome 端一致的错误码,界面按它显示文案 */
@Serializable
enum class RejectReason(val code: String) {
    @SerialName("locked") LOCKED("locked"),
    @SerialName("session_active") SESSION_ACTIVE("session_active"),
    @SerialName("mode_not_allowed") MODE_NOT_ALLOWED("mode_not_allowed"),
    @SerialName("invalid_duration") INVALID_DURATION("invalid_duration"),
    @SerialName("goal_too_short") GOAL_TOO_SHORT("goal_too_short"),
    @SerialName("invalid_interval") INVALID_INTERVAL("invalid_interval"),
    @SerialName("no_prompt") NO_PROMPT("no_prompt"),
    @SerialName("no_goal_session") NO_GOAL_SESSION("no_goal_session"),
    @SerialName("emergency_not_allowed") EMERGENCY_NOT_ALLOWED("emergency_not_allowed"),
    @SerialName("not_locked") NOT_LOCKED("not_locked"),
    @SerialName("emergency_limit") EMERGENCY_LIMIT("emergency_limit"),
}

@Serializable
enum class BlockReason {
    @SerialName("expired") EXPIRED,
    @SerialName("lockout") LOCKOUT,
}

@Serializable
sealed interface FsmEffect

/** 显示守门页 */
@Serializable
@SerialName("gate")
data object GateEffect : FsmEffect

/** 放行 */
@Serializable
@SerialName("allow")
data object AllowEffect : FsmEffect

/** reason: 拦截原因(expired 超时 / lockout 锁定期内) */
@Serializable
@SerialName("block")
data class BlockEffect(val reason: BlockReason) : FsmEffect

/** 弹出“完成了吗”询问 */
@Serializable
@SerialName("promptCheckIn")
data object PromptCheckInEffect : FsmEffect

/** 建议离开(连续未完成达到阈值) */
@Serializable
@SerialName("suggestLeave")
data object SuggestLeaveEffect : FsmEffect

/** session: 已结束的会话,需要写入历史 */
@Serializable
@SerialName("sessionEnded")
data class SessionEndedEffect(val session: Session) : FsmEffect

/** reason: 事件被拒绝的原因 */
@Serializable
@SerialName("rejected")
data class RejectedEffect(val reason: RejectReason) : FsmEffect

/**
 * runtime: 处理事件后的新运行态
 * effects: 本次事件产生的效果(按顺序)
 */
data class FsmResult(
    val runtime: RuleRuntime,
    val effects: List<FsmEffect>,
)

/** 运行态在某时刻对应的界面状态 */
enum class RuntimePhase { IDLE, TIME_SESSION, GOAL_SESSION, CHECK_IN, BLOCKED }
