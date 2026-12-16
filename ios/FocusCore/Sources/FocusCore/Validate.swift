import Foundation

// 规则草稿校验与跨设备导入校验。规范见 docs/spec/merge.md。

/// 旧版本的会话探针:限定时长功能已经移除,这类会话导入时直接丢弃,不做迁移。
/// 判定:mode 为 time、状态为 expired,或缺少目标文本 / 询问间隔 / 下次询问时间(新版本的会话都必须有目标)
private struct LegacySessionProbe: Decodable {
    private enum CodingKeys: String, CodingKey {
        case mode, status, goalText, checkInIntervalMin, nextCheckInAt
    }

    let isLegacy: Bool

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let mode = (try? c.decodeIfPresent(String.self, forKey: .mode)) ?? nil
        let status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? nil
        let goalText = (try? c.decodeIfPresent(String.self, forKey: .goalText)) ?? nil
        let interval = (try? c.decodeIfPresent(Int.self, forKey: .checkInIntervalMin)) ?? nil
        let nextCheckInAt = (try? c.decodeIfPresent(Int64.self, forKey: .nextCheckInAt)) ?? nil
        isLegacy = mode == "time" || status == "expired" || goalText == nil || interval == nil || nextCheckInAt == nil
    }
}

/// 导入时的会话:旧版本的会话解码为空,由 ExportPayload 丢弃
private struct ImportedSession: Decodable {
    let session: Session?

    init(from decoder: Decoder) throws {
        let probe = try LegacySessionProbe(from: decoder)
        session = probe.isLegacy ? nil : try Session(from: decoder)
    }
}

/// version: 导出格式版本(当前为 1)
/// exportedAt: 导出时间戳(毫秒)
/// rules: 规则列表
/// sessions: 已结束的会话历史(旧版本的限定时长会话读入时丢弃)
/// settings: 全局设置
public struct ExportPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var exportedAt: Int64?
    public var rules: [GuardRule]
    public var sessions: [Session]
    public var settings: Settings?

    private enum CodingKeys: String, CodingKey {
        case version, exportedAt, rules, sessions, settings
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        version = try c.decode(Int.self, forKey: .version)
        exportedAt = try c.decodeIfPresent(Int64.self, forKey: .exportedAt)
        rules = try c.decode([GuardRule].self, forKey: .rules)
        sessions = try c.decode([ImportedSession].self, forKey: .sessions).compactMap(\.session)
        settings = try c.decodeIfPresent(Settings.self, forKey: .settings)
    }

    public init(
        version: Int = 1,
        exportedAt: Int64? = nil,
        rules: [GuardRule] = [],
        sessions: [Session] = [],
        settings: Settings? = nil
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.rules = rules
        self.sessions = sessions
        self.settings = settings
    }
}

public func isValidImportPayload(_ data: ExportPayload) -> Bool {
    guard data.version == 1 else { return false }
    for r in data.rules {
        if r.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if !r.deleted {
            let trimmed = r.name.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty || trimmed.unicodeScalars.count > 30 { return false }
        }
        if !(1...120).contains(r.checkInIntervalMin) { return false }
        if !(0...3600).contains(r.graceLeaveSec) { return false }
        if !(1...20).contains(r.maxNotDoneCount) { return false }
        if r.targets.contains(where: { $0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            return false
        }
    }
    for s in data.sessions {
        if s.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
        if s.ruleId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return false }
    }
    return true
}
