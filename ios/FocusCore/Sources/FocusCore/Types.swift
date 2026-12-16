import Foundation

// 数据模型,与 docs/spec/data-model.md 保持一致;字段名和 JSON 编码与 Chrome / Android 完全相同。

/// deviceId: 最后修改该实体的设备标识
/// schemaVersion: 数据结构版本,用于跨版本迁移(当前为 1)
/// updatedAt: 最后修改时间戳(毫秒),合并时取较新者,相同则比较 deviceId
/// deleted: 软删除标记(墓碑),删除后保留记录,避免同步时被旧数据复活
public protocol SyncMeta: Sendable {
    var deviceId: String { get }
    var schemaVersion: Int { get }
    var updatedAt: Int64 { get }
    var deleted: Bool { get }
}

public enum TargetKind: String, Codable, Equatable, Sendable {
    case web
    case android
    case ios
    case harmony
}

/// kind: 目标类型(web 域名 / android 包名 / ios 选择集 / harmony token)
/// value: 域名、包名,或系统不透明数据
/// label: 展示名称
/// pathPrefix: 仅 web 使用,限定路径前缀,如 /shorts
/// addedAt: 添加时间戳
public struct GuardTarget: Codable, Equatable, Sendable {
    public var kind: TargetKind
    public var value: String
    public var label: String?
    public var pathPrefix: String?
    public var addedAt: Int64

    public init(
        kind: TargetKind,
        value: String,
        label: String? = nil,
        pathPrefix: String? = nil,
        addedAt: Int64 = 0
    ) {
        self.kind = kind
        self.value = value
        self.label = label
        self.pathPrefix = pathPrefix
        self.addedAt = addedAt
    }

    public var key: String {
        "\(kind.rawValue)|\(value)|\(pathPrefix ?? "")"
    }
}

/// id: 规则唯一标识
/// name: 规则名称
/// targets: 受控目标列表
/// enabled: 是否启用
/// checkInIntervalMin: 目标询问间隔上限(分钟),守门页只能选不大于它的档位
/// graceLeaveSec: 离开宽限秒数(托管平台不生效)
/// maxNotDoneCount: 连续“还没完成”升级提醒阈值
public struct GuardRule: SyncMeta, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var targets: [GuardTarget]
    public var enabled: Bool
    public var checkInIntervalMin: Int
    public var graceLeaveSec: Int
    public var maxNotDoneCount: Int
    public var deviceId: String
    public var schemaVersion: Int
    public var updatedAt: Int64
    public var deleted: Bool

    public init(
        id: String,
        name: String,
        targets: [GuardTarget] = [],
        enabled: Bool = true,
        checkInIntervalMin: Int = 15,
        graceLeaveSec: Int = 600,
        maxNotDoneCount: Int = 3,
        deviceId: String,
        schemaVersion: Int = FocusConstants.schemaVersion,
        updatedAt: Int64,
        deleted: Bool = false
    ) {
        self.id = id
        self.name = name
        self.targets = targets
        self.enabled = enabled
        self.checkInIntervalMin = checkInIntervalMin
        self.graceLeaveSec = graceLeaveSec
        self.maxNotDoneCount = maxNotDoneCount
        self.deviceId = deviceId
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

public enum CheckInAnswer: String, Codable, Equatable, Sendable {
    case done
    case notYet
    case giveUp
}

public enum FinishAnswer: String, Codable, Equatable, Sendable {
    case done
    case giveUp
}

/// active: 进行中
/// ended: 已结束(完成、放弃、离开超时都记为 ended,具体回答见 checkIns)
public enum SessionStatus: String, Equatable, Sendable {
    case active
    case ended
}

extension SessionStatus: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "active": self = .active
        case "ended", "completed", "abandoned": self = .ended
        default:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "未知会话状态: \(raw)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public struct CheckInRecord: Codable, Equatable, Sendable {
    public var at: Int64
    public var answer: CheckInAnswer

    public init(at: Int64, answer: CheckInAnswer) {
        self.at = at
        self.answer = answer
    }
}

/// id: 会话唯一标识
/// ruleId: 所属规则
/// startedAt: 开始时间戳
/// endedAt: 结束时间戳(进行中为空)
/// goalText: 本次目标文本
/// checkInIntervalMin: 当前询问间隔(分钟),升级提醒时会被缩短
/// nextCheckInAt: 下一次询问时间戳
/// awaitingAnswerSince: 已弹出询问、正在等待回答的起始时间戳,未询问时为空
/// leftAt: 用户离开目标的时间戳,在目标内时为空
/// awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉
/// targetValue: 触发本次会话的目标(域名或包名),事件没带时为空
/// targetLabel: 触发目标的展示名,事件没带时为空
/// checkIns: 询问记录
/// status: 会话状态(active / ended)
public struct Session: SyncMeta, Codable, Equatable, Sendable {
    public var id: String
    public var ruleId: String
    public var startedAt: Int64
    public var endedAt: Int64?
    public var goalText: String
    public var checkInIntervalMin: Int
    public var nextCheckInAt: Int64
    public var awaitingAnswerSince: Int64?
    public var leftAt: Int64?
    public var awayMs: Int64?
    public var targetValue: String?
    public var targetLabel: String?
    public var checkIns: [CheckInRecord]
    public var status: SessionStatus
    public var deviceId: String
    public var schemaVersion: Int
    public var updatedAt: Int64
    public var deleted: Bool

    public init(
        id: String,
        ruleId: String,
        startedAt: Int64,
        endedAt: Int64? = nil,
        goalText: String,
        checkInIntervalMin: Int,
        nextCheckInAt: Int64,
        awaitingAnswerSince: Int64? = nil,
        leftAt: Int64? = nil,
        awayMs: Int64? = nil,
        targetValue: String? = nil,
        targetLabel: String? = nil,
        checkIns: [CheckInRecord] = [],
        status: SessionStatus = .active,
        deviceId: String,
        schemaVersion: Int = FocusConstants.schemaVersion,
        updatedAt: Int64,
        deleted: Bool = false
    ) {
        self.id = id
        self.ruleId = ruleId
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.goalText = goalText
        self.checkInIntervalMin = checkInIntervalMin
        self.nextCheckInAt = nextCheckInAt
        self.awaitingAnswerSince = awaitingAnswerSince
        self.leftAt = leftAt
        self.awayMs = awayMs
        self.targetValue = targetValue
        self.targetLabel = targetLabel
        self.checkIns = checkIns
        self.status = status
        self.deviceId = deviceId
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

/// ruleId: 所属规则
/// session: 进行中的会话,没有则为空
public struct RuleRuntime: Codable, Equatable, Sendable {
    public var ruleId: String
    public var session: Session?

    public init(ruleId: String, session: Session? = nil) {
        self.ruleId = ruleId
        self.session = session
    }
}

public struct Settings: SyncMeta, Codable, Equatable, Sendable {
    public var notificationsEnabled: Bool
    public var deviceId: String
    public var schemaVersion: Int
    public var updatedAt: Int64
    public var deleted: Bool

    public init(
        notificationsEnabled: Bool = true,
        deviceId: String,
        schemaVersion: Int = FocusConstants.schemaVersion,
        updatedAt: Int64,
        deleted: Bool = false
    ) {
        self.notificationsEnabled = notificationsEnabled
        self.deviceId = deviceId
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.deleted = deleted
    }
}

public struct FsmContext: Codable, Equatable, Sendable {
    public var deviceId: String
    public var tzOffsetMin: Int

    public init(deviceId: String, tzOffsetMin: Int) {
        self.deviceId = deviceId
        self.tzOffsetMin = tzOffsetMin
    }
}

public enum FsmEvent: Equatable, Sendable {
    case open(at: Int64)
    case startGoal(at: Int64, sessionId: String, goalText: String, intervalMin: Int, targetValue: String? = nil, targetLabel: String? = nil)
    case tick(at: Int64)
    case answer(at: Int64, answer: CheckInAnswer)
    case finish(at: Int64, answer: FinishAnswer)
    case leave(at: Int64)
    case `return`(at: Int64)
    case usageDue(at: Int64)

    public var at: Int64 {
        switch self {
        case .open(let at),
             .startGoal(let at, _, _, _, _, _),
             .tick(let at),
             .answer(let at, _),
             .finish(let at, _),
             .leave(let at),
             .return(let at),
             .usageDue(let at):
            return at
        }
    }
}

public enum RejectReason: String, Codable, Equatable, Sendable {
    case sessionActive = "session_active"
    case goalTooShort = "goal_too_short"
    case invalidInterval = "invalid_interval"
    case noPrompt = "no_prompt"
    case noGoalSession = "no_goal_session"
}

public enum FsmEffect: Equatable, Sendable {
    case gate
    case allow
    case promptCheckIn
    case suggestLeave
    case sessionEnded(session: Session)
    case rejected(reason: RejectReason)
}

public struct FsmResult: Equatable, Sendable {
    public var runtime: RuleRuntime
    public var effects: [FsmEffect]

    public init(runtime: RuleRuntime, effects: [FsmEffect]) {
        self.runtime = runtime
        self.effects = effects
    }
}

public enum RuntimePhase: String, Equatable, Sendable {
    case idle
    case goalSession
    case checkIn
}
