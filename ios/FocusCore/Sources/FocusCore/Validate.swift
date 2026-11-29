import Foundation

// 规则草稿校验与跨设备导入校验。规范见 docs/spec/merge.md。

public struct ExportPayload: Codable, Equatable, Sendable {
    public var version: Int
    public var exportedAt: Int64?
    public var rules: [GuardRule]
    public var sessions: [Session]
    public var settings: Settings?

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
        if r.durationOptionsMin.isEmpty || !r.durationOptionsMin.allSatisfy({ (1...1440).contains($0) }) {
            return false
        }
        if !(1...1440).contains(r.defaultDurationMin) { return false }
        if !(0...1440).contains(r.lockoutMin) { return false }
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
