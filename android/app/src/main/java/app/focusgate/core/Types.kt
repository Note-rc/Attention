package app.focusgate.core

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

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
 * id: 规则唯一标识
 * name: 规则名称,如“短视频”“资讯”
 * targets: 受控目标列表,同一规则下的多个目标共用同一套设置
 * enabled: 是否启用
 * mode: 守门模式(time 时间控制 / goal 计划目标 / ask 每次询问)
 * defaultDurationMin: 时间控制守门页默认选中的时长(分钟),仅影响默认选项
 * durationOptionsMin: 时间控制可选的时长档位(分钟),最大值即时长上限
 * lockoutMin: 超时后的锁定时长(分钟),0 表示仅拦截当次
 * checkInIntervalMin: 计划目标询问间隔的上限(分钟),守门页只能选不大于它的档位
 * graceLeaveSec: 跨端兼容的离开宽限秒数;Android 使用 closedGraceMs 策略(收起 3 分钟才结束),不读这个字段
 * maxNotDoneCount: 连续“还没完成”达到多少次后升级提醒
 * strictness: 绕过强度(none 无法绕过 / friction 摩擦解锁 / relaxed 宽松)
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

/** 会话状态:ACTIVE 进行中,ENDED 用户自己结束,EXPIRED 时间到被拦截 */
@Serializable(with = SessionStatusSerializer::class)
enum class SessionStatus { ACTIVE, ENDED, EXPIRED }

/** 写出 active / ended / expired;读取时把旧版本的 completed、abandoned 当作 ended */
object SessionStatusSerializer : KSerializer<SessionStatus> {
    override val descriptor: SerialDescriptor = PrimitiveSerialDescriptor("SessionStatus", PrimitiveKind.STRING)

    override fun serialize(encoder: Encoder, value: SessionStatus) = encoder.encodeString(
        when (value) {
            SessionStatus.ACTIVE -> "active"
            SessionStatus.ENDED -> "ended"
            SessionStatus.EXPIRED -> "expired"
        },
    )

    override fun deserialize(decoder: Decoder): SessionStatus = when (val v = decoder.decodeString()) {
        "active" -> SessionStatus.ACTIVE
        "ended", "completed", "abandoned" -> SessionStatus.ENDED
        "expired" -> SessionStatus.EXPIRED
        else -> throw SerializationException("未知的会话状态: $v")
    }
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
 * closedAt: 仅 Android:目标被“收起”(回到桌面、熄屏、锁屏)的起始时间戳;切到别的应用(后台)或在目标内时为空。
 *   超过 closedGraceMs 没回来,会话结束。结束或返回后清除,不会出现在历史会话里
 * awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉;从没离开过为空
 * emergency: 是否为紧急解锁产生的会话
 * targetValue: 触发本次会话的目标标识(应用包名或网站域名),统计里按它展示;旧数据或没带时为空
 * targetLabel: 触发目标的展示名(应用名或域名),统计里直接显示它
 * checkIns: 询问记录(时间与回答)
 * status: 会话状态(active 进行中 / ended 用户自己结束 / expired 时间到被拦截)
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
    val closedAt: Long? = null,
    val awayMs: Long? = null,
    val emergency: Boolean? = null,
    val targetValue: String? = null,
    val targetLabel: String? = null,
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
 * notificationsEnabled: 是否允许系统通知兜底
 */
@Serializable
data class Settings(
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
 * closedGraceMs: 仅 Android 使用。不为空时,离开只暂停会话,不按 graceLeaveSec 结束;
 *   只有目标被“收起”(LeaveEvent.closed)连续超过这个毫秒数没回来,会话才结束。
 *   为空时走默认的 graceLeaveSec 策略,共享测试向量验证的就是默认策略
 */
@Serializable
data class FsmContext(
    val deviceId: String,
    val tzOffsetMin: Int,
    val closedGraceMs: Long? = null,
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
 * targetValue: 触发本次会话的目标标识(应用包名或域名),可不带
 * targetLabel: 触发目标的展示名,可不带
 */
@Serializable
@SerialName("startTime")
data class StartTimeEvent(
    override val at: Long,
    val sessionId: String,
    val durationMin: Int,
    val targetValue: String? = null,
    val targetLabel: String? = null,
) : FsmEvent

/**
 * sessionId: 新会话 ID
 * goalText: 本次目标
 * intervalMin: 询问间隔(分钟)
 * targetValue: 触发本次会话的目标标识(应用包名或域名),可不带
 * targetLabel: 触发目标的展示名,可不带
 */
@Serializable
@SerialName("startGoal")
data class StartGoalEvent(
    override val at: Long,
    val sessionId: String,
    val goalText: String,
    val intervalMin: Int,
    val targetValue: String? = null,
    val targetLabel: String? = null,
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

/**
 * 用户离开目标。
 * closed: 仅 Android(ctx.closedGraceMs 不为空时生效):离开的方式是“收起”(回到桌面、熄屏、锁屏)而不是切到别的应用。
 *   已经离开的会话再次收到它,只更新“收起”状态:变为收起时记下起点,变回后台时清除起点
 */
@Serializable
@SerialName("leave")
data class LeaveEvent(override val at: Long, val closed: Boolean = false) : FsmEvent

/** 用户回到目标 */
@Serializable
@SerialName("return")
data class ReturnEvent(override val at: Long) : FsmEvent

/**
 * sessionId: 紧急解锁产生的会话 ID
 * targetValue: 触发本次会话的目标标识(应用包名或域名),可不带
 * targetLabel: 触发目标的展示名,可不带
 */
@Serializable
@SerialName("emergencyUnlock")
data class EmergencyUnlockEvent(
    override val at: Long,
    val sessionId: String,
    val targetValue: String? = null,
    val targetLabel: String? = null,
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
