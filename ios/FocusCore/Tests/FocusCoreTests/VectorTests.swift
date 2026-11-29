import Testing
import Foundation
@testable import FocusCore

/// 读取仓库根目录下 docs/spec/test-vectors/*.json 对 FocusCore 做跨端一致性验证(基于 Swift Testing,仅需 Swift CLI)
@Suite("FocusCore Shared Vectors")
struct VectorTests {
    private func vectorsDir() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // FocusCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // FocusCore
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("docs/spec/test-vectors")
    }

    private func loadJSON(_ name: String) throws -> [String: Any] {
        let url = vectorsDir().appendingPathComponent(name)
        let data = try Data(contentsOf: url)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: - Helpers

    private func expandTarget(_ raw: Any) -> GuardTarget {
        if let str = raw as? String {
            let parts = str.split(separator: ":", maxSplits: 1).map(String.init)
            let kind = TargetKind(rawValue: parts[0])!
            let rest = parts[1]
            if kind == .web, let slash = rest.firstIndex(of: "/") {
                let value = String(rest[..<slash])
                let prefix = String(rest[slash...])
                return GuardTarget(kind: kind, value: value, pathPrefix: prefix, addedAt: 0)
            }
            return GuardTarget(kind: kind, value: rest, addedAt: 0)
        }
        let d = raw as! [String: Any]
        return GuardTarget(
            kind: TargetKind(rawValue: d["kind"] as! String)!,
            value: d["value"] as! String,
            label: d["label"] as? String,
            pathPrefix: d["pathPrefix"] as? String,
            addedAt: (d["addedAt"] as? NSNumber)?.int64Value ?? 0
        )
    }

    private func decodeRule(_ base: [String: Any], override: [String: Any]? = nil) -> GuardRule {
        var merged = base
        if let ov = override {
            for (k, v) in ov { merged[k] = v }
        }
        let targets = (merged["targets"] as? [Any] ?? []).map(expandTarget)
        return GuardRule(
            id: merged["id"] as! String,
            name: merged["name"] as! String,
            targets: targets,
            enabled: merged["enabled"] as? Bool ?? true,
            mode: RuleMode(rawValue: merged["mode"] as? String ?? "ask")!,
            defaultDurationMin: (merged["defaultDurationMin"] as? NSNumber)?.intValue ?? 15,
            durationOptionsMin: (merged["durationOptionsMin"] as? [NSNumber] ?? [5, 10, 15, 30]).map(\.intValue),
            lockoutMin: (merged["lockoutMin"] as? NSNumber)?.intValue ?? 30,
            checkInIntervalMin: (merged["checkInIntervalMin"] as? NSNumber)?.intValue ?? 15,
            graceLeaveSec: (merged["graceLeaveSec"] as? NSNumber)?.intValue ?? 60,
            maxNotDoneCount: (merged["maxNotDoneCount"] as? NSNumber)?.intValue ?? 3,
            strictness: Strictness(rawValue: merged["strictness"] as? String ?? "friction")!,
            deviceId: merged["deviceId"] as? String ?? "dev-a",
            schemaVersion: (merged["schemaVersion"] as? NSNumber)?.intValue ?? 1,
            updatedAt: (merged["updatedAt"] as? NSNumber)?.int64Value ?? 0,
            deleted: merged["deleted"] as? Bool ?? false
        )
    }

    private func decodeSession(_ d: [String: Any]) -> Session {
        let checkInsRaw = d["checkIns"] as? [[String: Any]] ?? []
        let checkIns = checkInsRaw.map {
            CheckInRecord(at: ($0["at"] as! NSNumber).int64Value, answer: CheckInAnswer(rawValue: $0["answer"] as! String)!)
        }
        let statusRaw = d["status"] as? String ?? "active"
        let status: SessionStatus = switch statusRaw {
        case "active": .active
        case "ended", "completed", "abandoned": .ended
        case "expired": .expired
        default: fatalError("unknown status \(statusRaw)")
        }
        return Session(
            id: d["id"] as! String,
            ruleId: d["ruleId"] as? String ?? "r1",
            mode: SessionMode(rawValue: d["mode"] as? String ?? "time")!,
            startedAt: (d["startedAt"] as? NSNumber)?.int64Value ?? 0,
            endedAt: (d["endedAt"] as? NSNumber)?.int64Value,
            deadlineAt: (d["deadlineAt"] as? NSNumber)?.int64Value,
            goalText: d["goalText"] as? String,
            checkInIntervalMin: (d["checkInIntervalMin"] as? NSNumber)?.intValue,
            nextCheckInAt: (d["nextCheckInAt"] as? NSNumber)?.int64Value,
            awaitingAnswerSince: (d["awaitingAnswerSince"] as? NSNumber)?.int64Value,
            leftAt: (d["leftAt"] as? NSNumber)?.int64Value,
            awayMs: (d["awayMs"] as? NSNumber)?.int64Value,
            emergency: d["emergency"] as? Bool,
            targetValue: d["targetValue"] as? String,
            targetLabel: d["targetLabel"] as? String,
            checkIns: checkIns,
            status: status,
            deviceId: d["deviceId"] as? String ?? "dev-a",
            schemaVersion: (d["schemaVersion"] as? NSNumber)?.intValue ?? 1,
            updatedAt: (d["updatedAt"] as? NSNumber)?.int64Value ?? 0,
            deleted: d["deleted"] as? Bool ?? false
        )
    }

    private func decodeRuntime(_ d: [String: Any]) -> RuleRuntime {
        RuleRuntime(
            ruleId: d["ruleId"] as? String ?? "r1",
            session: (d["session"] as? [String: Any]).map(decodeSession),
            lockedUntil: (d["lockedUntil"] as? NSNumber)?.int64Value,
            emergencyDay: d["emergencyDay"] as? String,
            emergencyUsed: (d["emergencyUsed"] as? NSNumber)?.intValue
        )
    }

    private func decodeSettings(_ d: [String: Any]) -> Settings {
        Settings(
            notificationsEnabled: d["notificationsEnabled"] as? Bool ?? true,
            deviceId: d["deviceId"] as? String ?? "dev-a",
            schemaVersion: (d["schemaVersion"] as? NSNumber)?.intValue ?? 1,
            updatedAt: (d["updatedAt"] as? NSNumber)?.int64Value ?? 0,
            deleted: d["deleted"] as? Bool ?? false
        )
    }

    private func decodeEvent(_ d: [String: Any]) -> FsmEvent {
        let type = d["type"] as! String
        let at = (d["at"] as! NSNumber).int64Value
        switch type {
        case "open": return .open(at: at)
        case "startTime":
            return .startTime(
                at: at,
                sessionId: d["sessionId"] as! String,
                durationMin: (d["durationMin"] as! NSNumber).intValue,
                targetValue: d["targetValue"] as? String,
                targetLabel: d["targetLabel"] as? String
            )
        case "startGoal":
            return .startGoal(
                at: at,
                sessionId: d["sessionId"] as! String,
                goalText: d["goalText"] as! String,
                intervalMin: (d["intervalMin"] as! NSNumber).intValue,
                targetValue: d["targetValue"] as? String,
                targetLabel: d["targetLabel"] as? String
            )
        case "tick": return .tick(at: at)
        case "answer": return .answer(at: at, answer: CheckInAnswer(rawValue: d["answer"] as! String)!)
        case "finish": return .finish(at: at, answer: FinishAnswer(rawValue: d["answer"] as! String)!)
        case "leave": return .leave(at: at)
        case "return": return .return(at: at)
        case "emergencyUnlock":
            return .emergencyUnlock(
                at: at,
                sessionId: d["sessionId"] as! String,
                targetValue: d["targetValue"] as? String,
                targetLabel: d["targetLabel"] as? String
            )
        case "usageDue": return .usageDue(at: at)
        default: fatalError("unknown event \(type)")
        }
    }

    private func encodeToDict<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func effectToDict(_ effect: FsmEffect) throws -> [String: Any] {
        switch effect {
        case .gate: return ["type": "gate"]
        case .allow: return ["type": "allow"]
        case .block(let reason): return ["type": "block", "reason": reason.rawValue]
        case .promptCheckIn: return ["type": "promptCheckIn"]
        case .suggestLeave: return ["type": "suggestLeave"]
        case .sessionEnded(let s): return ["type": "sessionEnded", "session": try encodeToDict(s)]
        case .rejected(let reason): return ["type": "rejected", "reason": reason.rawValue]
        }
    }

    private func assertSubset(_ actual: Any?, expected: Any, path: String) {
        if expected is NSNull {
            #expect(actual == nil || actual is NSNull, "\(path): expected null/absent, got \(String(describing: actual))")
            return
        }
        if let expDict = expected as? [String: Any] {
            guard let actDict = actual as? [String: Any] else {
                Issue.record("\(path): expected object, got \(String(describing: actual))")
                return
            }
            for (k, v) in expDict {
                if k == "targets", let expTargets = v as? [Any] {
                    let expanded = try! expTargets.map { try encodeToDict(expandTarget($0)) }
                    assertSubset(actDict[k], expected: expanded, path: "\(path).\(k)")
                } else {
                    assertSubset(actDict[k], expected: v, path: "\(path).\(k)")
                }
            }
            return
        }
        if let expArr = expected as? [Any] {
            guard let actArr = actual as? [Any] else {
                Issue.record("\(path): expected array, got \(String(describing: actual))")
                return
            }
            #expect(actArr.count == expArr.count, "\(path): array length mismatch")
            for (i, item) in expArr.enumerated() where i < actArr.count {
                assertSubset(actArr[i], expected: item, path: "\(path)[\(i)]")
            }
            return
        }
        if let expNum = expected as? NSNumber, let actNum = actual as? NSNumber {
            if CFGetTypeID(expNum) == CFBooleanGetTypeID() || CFGetTypeID(actNum) == CFBooleanGetTypeID() {
                #expect(expNum.boolValue == actNum.boolValue, "\(path): bool mismatch")
            } else {
                #expect(expNum.int64Value == actNum.int64Value, "\(path): number mismatch")
            }
            return
        }
        if let expStr = expected as? String, let actStr = actual as? String {
            #expect(actStr == expStr, "\(path): string mismatch")
            return
        }
        Issue.record("\(path): mismatch actual=\(String(describing: actual)) expected=\(expected)")
    }

    private func runFsmFile(_ filename: String) throws {
        let root = try loadJSON(filename)
        let baseRuleDict = root["baseRule"] as! [String: Any]
        let defaultCtxDict = root["ctx"] as! [String: Any]
        let defaultCtx = FsmContext(
            deviceId: defaultCtxDict["deviceId"] as! String,
            tzOffsetMin: (defaultCtxDict["tzOffsetMin"] as! NSNumber).intValue
        )

        let cases = root["cases"] as? [[String: Any]] ?? []
        for c in cases {
            let name = c["name"] as! String
            let rule = decodeRule(baseRuleDict, override: c["rule"] as? [String: Any])
            let ctx: FsmContext
            if let cd = c["ctx"] as? [String: Any] {
                ctx = FsmContext(deviceId: cd["deviceId"] as! String, tzOffsetMin: (cd["tzOffsetMin"] as! NSNumber).intValue)
            } else {
                ctx = defaultCtx
            }
            var runtime = RuleRuntime(ruleId: rule.id)
            let steps = c["steps"] as! [[String: Any]]
            for (idx, st) in steps.enumerated() {
                let event = decodeEvent(st["event"] as! [String: Any])
                let result = step(runtime: runtime, rule: rule, event: event, ctx: ctx)
                runtime = result.runtime
                let expect = st["expect"] as! [String: Any]
                if let expEffects = expect["effects"] as? [Any] {
                    let actEffects = try result.effects.map(effectToDict)
                    assertSubset(actEffects, expected: expEffects, path: "\(filename)::\(name)[step \(idx)].effects")
                }
                if let expRuntime = expect["runtime"] {
                    let actRuntime = try encodeToDict(runtime)
                    assertSubset(actRuntime, expected: expRuntime, path: "\(filename)::\(name)[step \(idx)].runtime")
                }
            }
        }

        let wakeCases = root["wakeCases"] as? [[String: Any]] ?? []
        for wc in wakeCases {
            let name = wc["name"] as! String
            let rule = decodeRule(baseRuleDict, override: wc["rule"] as? [String: Any])
            let runtime = decodeRuntime(wc["runtime"] as! [String: Any])
            let actual = nextWakeAt(runtime: runtime, rule: rule)
            if wc["expect"] is NSNull {
                #expect(actual == nil, "\(filename)::wake::\(name)")
            } else {
                #expect(actual == (wc["expect"] as! NSNumber).int64Value, "\(filename)::wake::\(name)")
            }
        }
    }

    // MARK: - Tests

    @Test("fsm.json 全部状态机与唤醒向量")
    func testFsmVectors() throws {
        try runFsmFile("fsm.json")
    }

    @Test("fsm-managed.json 托管平台 usageDue 向量")
    func testFsmManagedVectors() throws {
        try runFsmFile("fsm-managed.json")
    }

    @Test("merge.json 全部合并向量")
    func testMergeVectors() throws {
        let root = try loadJSON("merge.json")
        let baseRuleDict = root["baseRule"] as! [String: Any]

        for c in (root["ruleCases"] as? [[String: Any]] ?? []) {
            let name = c["name"] as! String
            let local = (c["local"] as! [[String: Any]]).map { decodeRule(baseRuleDict, override: $0) }
            let remote = (c["remote"] as! [[String: Any]]).map { decodeRule(baseRuleDict, override: $0) }
            let actual = try mergeRules(local: local, remote: remote).map(encodeToDict)
            assertSubset(actual, expected: c["expect"]!, path: "merge.ruleCases::\(name)")
        }

        for c in (root["sessionCases"] as? [[String: Any]] ?? []) {
            let name = c["name"] as! String
            let local = (c["local"] as! [[String: Any]]).map(decodeSession)
            let remote = (c["remote"] as! [[String: Any]]).map(decodeSession)
            let actual = try mergeSessions(local: local, remote: remote).map(encodeToDict)
            assertSubset(actual, expected: c["expect"]!, path: "merge.sessionCases::\(name)")
        }

        for c in (root["settingsCases"] as? [[String: Any]] ?? []) {
            let name = c["name"] as! String
            let local = decodeSettings(c["local"] as! [String: Any])
            let remote = decodeSettings(c["remote"] as! [String: Any])
            let actual = try encodeToDict(mergeSettings(local: local, remote: remote))
            assertSubset(actual, expected: c["expect"]!, path: "merge.settingsCases::\(name)")
        }
    }

    @Test("导出过滤仅本设备 token 与跨设备导入校验")
    func testExportFilterAndImportValidation() {
        var rule = FocusConstants.createDefaultRule(id: "r1", deviceId: "d1", now: 100)
        rule.targets = [
            GuardTarget(kind: .web, value: "youtube.com"),
            GuardTarget(kind: .android, value: "com.example.video"),
            GuardTarget(kind: .ios, value: "opaque-ios"),
            GuardTarget(kind: .harmony, value: "opaque-hm"),
        ]
        let stripped = stripDeviceLocalTargets([rule])
        #expect(stripped[0].targets.map(\.kind) == [.web, .android])
        #expect(isValidImportPayload(ExportPayload(version: 1, rules: [rule])))

        var badRule = rule
        badRule.lockoutMin = -1
        #expect(!isValidImportPayload(ExportPayload(version: 1, rules: [badRule])))
    }
}
