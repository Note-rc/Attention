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

public enum RuleMode: String, Codable, Equatable, Sendable {
    case time
    case goal
    case ask
}

public enum Strictness: String, Codable, Equatable, Sendable {
    case none
    case friction
    case relaxed
}

/// id: 规则唯一标识
/// name: 规则名称
/// targets: 受控目标列表
/// enabled: 是否启用
/// mode: 守门模式(time / goal / ask)
/// defaultDurationMin: 时间控制默认时长(分钟)
/// durationOptionsMin: 时间控制可选档位(分钟)
/// lockoutMin: 超时锁定时长(分钟),0 表示仅拦截当次
/// checkInIntervalMin: 计划目标询问间隔上限(分钟)
/// graceLeaveSec: 离开宽限秒数(托管平台不生效)
/// maxNotDoneCount: 连续“还没完成”升级提醒阈值
/// strictness: 绕过强度(none / friction / relaxed)
public struct GuardRule: SyncMeta, Codable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var targets: [GuardTarget]
    public var enabled: Bool
    public var mode: RuleMode
    public var defaultDurationMin: Int
    public var durationOptionsMin: [Int]
    public var lockoutMin: Int
    public var checkInIntervalMin: Int
    public var graceLeaveSec: Int
    public var maxNotDoneCount: Int
    public var strictness: Strictness
    public var deviceId: String
    public var schemaVersion: Int
    public var updatedAt: Int64
    public var deleted: Bool

    public init(
        id: String,
        name: String,
        targets: [GuardTarget] = [],
        enabled: Bool = true,
        mode: RuleMode = .ask,
        defaultDurationMin: Int = 15,
        durationOptionsMin: [Int] = [5, 10, 15, 30],
        lockoutMin: Int = 30,
        checkInIntervalMin: Int = 15,
        graceLeaveSec: Int = 600,
        maxNotDoneCount: Int = 3,
        strictness: Strictness = .friction,
        deviceId: String,
        schemaVersion: Int = FocusConstants.schemaVersion,
        updatedAt: Int64,
        deleted: Bool = false
    ) {
        self.id = id
        self.name = name
        self.targets = targets
        self.enabled = enabled
        self.mode = mode
        self.defaultDurationMin = defaultDurationMin
        self.durationOptionsMin = durationOptionsMin
        self.lockoutMin = lockoutMin
        self.checkInIntervalMin = checkInIntervalMin
        self.graceLeaveSec = graceLeaveSec
        self.maxNotDoneCount = maxNotDoneCount
        self.strictness = strictness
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

public enum SessionStatus: String, Equatable, Sendable {
    case active
    case ended
    case expired
}

extension SessionStatus: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "active": self = .active
        case "ended", "completed", "abandoned": self = .ended
        case "expired": self = .expired
        default:
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "未知会话状态: \(raw)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum SessionMode: String, Codable, Equatable, Sendable {
    case time
    case goal
}

public struct CheckInRecord: Codable, Equatable, Sendable {
    public var at: Int64
    public var answer: CheckInAnswer

    public init(at: Int64, answer: CheckInAnswer) {
        self.at = at
        self.answer = answer
    }
}

public struct Session: SyncMeta, Codable, Equatable, Sendable {
    public var id: String
    public var ruleId: String
    public var mode: SessionMode
    public var startedAt: Int64
    public var endedAt: Int64?
    public var deadlineAt: Int64?
    public var goalText: String?
    public var checkInIntervalMin: Int?
    public var nextCheckInAt: Int64?
    public var awaitingAnswerSince: Int64?
    public var leftAt: Int64?
    public var awayMs: Int64?
    public var emergency: Bool?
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
        mode: SessionMode,
        startedAt: Int64,
        endedAt: Int64? = nil,
        deadlineAt: Int64? = nil,
        goalText: String? = nil,
        checkInIntervalMin: Int? = nil,
        nextCheckInAt: Int64? = nil,
        awaitingAnswerSince: Int64? = nil,
        leftAt: Int64? = nil,
        awayMs: Int64? = nil,
        emergency: Bool? = nil,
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
        self.mode = mode
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.deadlineAt = deadlineAt
        self.goalText = goalText
        self.checkInIntervalMin = checkInIntervalMin
        self.nextCheckInAt = nextCheckInAt
        self.awaitingAnswerSince = awaitingAnswerSince
        self.leftAt = leftAt
        self.awayMs = awayMs
        self.emergency = emergency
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

public struct RuleRuntime: Codable, Equatable, Sendable {
    public var ruleId: String
    public var session: Session?
    public var lockedUntil: Int64?
    public var emergencyDay: String?
    public var emergencyUsed: Int?

    public init(
        ruleId: String,
        session: Session? = nil,
        lockedUntil: Int64? = nil,
        emergencyDay: String? = nil,
        emergencyUsed: Int? = nil
    ) {
        self.ruleId = ruleId
        self.session = session
        self.lockedUntil = lockedUntil
        self.emergencyDay = emergencyDay
        self.emergencyUsed = emergencyUsed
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
    case startTime(at: Int64, sessionId: String, durationMin: Int, targetValue: String? = nil, targetLabel: String? = nil)
    case startGoal(at: Int64, sessionId: String, goalText: String, intervalMin: Int, targetValue: String? = nil, targetLabel: String? = nil)
    case tick(at: Int64)
    case answer(at: Int64, answer: CheckInAnswer)
    case finish(at: Int64, answer: FinishAnswer)
    case leave(at: Int64)
    case `return`(at: Int64)
    case emergencyUnlock(at: Int64, sessionId: String, targetValue: String? = nil, targetLabel: String? = nil)
    case usageDue(at: Int64)

    public var at: Int64 {
        switch self {
        case .open(let at),
             .startTime(let at, _, _, _, _),
             .startGoal(let at, _, _, _, _, _),
             .tick(let at),
             .answer(let at, _),
             .finish(let at, _),
             .leave(let at),
             .return(let at),
             .emergencyUnlock(let at, _, _, _),
             .usageDue(let at):
            return at
        }
    }
}

public enum RejectReason: String, Codable, Equatable, Sendable {
    case locked
    case sessionActive = "session_active"
    case modeNotAllowed = "mode_not_allowed"
    case invalidDuration = "invalid_duration"
    case goalTooShort = "goal_too_short"
    case invalidInterval = "invalid_interval"
    case noPrompt = "no_prompt"
    case noGoalSession = "no_goal_session"
    case emergencyNotAllowed = "emergency_not_allowed"
    case notLocked = "not_locked"
    case emergencyLimit = "emergency_limit"
}

public enum BlockReason: String, Codable, Equatable, Sendable {
    case expired
    case lockout
}

public enum FsmEffect: Equatable, Sendable {
    case gate
    case allow
    case block(reason: BlockReason)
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
    case timeSession
    case goalSession
    case checkIn
    case blocked
}
