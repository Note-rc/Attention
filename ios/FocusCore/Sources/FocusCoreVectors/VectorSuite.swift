import Foundation
import FocusCore

// 共享测试向量(docs/spec/test-vectors/*.json)的执行器。
// 不依赖任何测试框架:`swift run FocusCoreVectorRunner` 只需 Swift 工具链即可运行(Command Line Tools 即可),
// 测试目标 FocusCoreTests 再用 Swift Testing 包一层,供 Xcode / 完整工具链使用。
// 向量格式与子集匹配语义见 docs/spec/test-vectors/README.md。

/// 向量执行器:逐个用例执行并把不匹配项收集到 `failures`,不抛出断言。
public final class VectorSuite {
    /// 所有不匹配项的描述,为空表示全部通过
    public private(set) var failures: [String] = []
    /// 已执行的用例数(fsm / wake / merge 用例),用来防止“空跑也算通过”
    public private(set) var cases = 0
    /// 已执行的比较次数
    public private(set) var checks = 0

    private let dir: URL

    /// vectorsDir: 向量 JSON 所在目录,默认指向仓库内的 docs/spec/test-vectors
    public init(vectorsDir: URL = VectorSuite.defaultVectorsDir) {
        self.dir = vectorsDir
    }

    /// 仓库内向量目录(按本源文件相对位置推算,仅适用于在仓库内构建)
    public static var defaultVectorsDir: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // FocusCoreVectors
            .deletingLastPathComponent() // Sources
            .deletingLastPathComponent() // FocusCore
            .deletingLastPathComponent() // ios
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("docs/spec/test-vectors")
    }

    // MARK: - 入口

    /// 运行全部向量:fsm.json、fsm-managed.json、merge.json 与导出过滤 / 导入校验
    public func runAll() throws {
        try runFsmFile("fsm.json")
        try runFsmFile("fsm-managed.json")
        try runMergeFile("merge.json")
        runExportAndImportChecks()
        runLegacyImportChecks()
    }

    /// 运行会话状态机向量文件(`cases` 与 `wakeCases`)
    /// filename: 向量文件名,如 fsm.json
    public func runFsmFile(_ filename: String) throws {
        let root = try loadJSON(filename)
        let baseRuleDict = root["baseRule"] as! [String: Any]
        let defaultCtxDict = root["ctx"] as! [String: Any]
        let defaultCtx = FsmContext(
            deviceId: defaultCtxDict["deviceId"] as! String,
            tzOffsetMin: (defaultCtxDict["tzOffsetMin"] as! NSNumber).intValue
        )

        for c in (root["cases"] as? [[String: Any]] ?? []) {
            cases += 1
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

        for wc in (root["wakeCases"] as? [[String: Any]] ?? []) {
            cases += 1
            let name = wc["name"] as! String
            let rule = decodeRule(baseRuleDict, override: wc["rule"] as? [String: Any])
            let runtime = decodeRuntime(wc["runtime"] as! [String: Any])
            let actual = nextWakeAt(runtime: runtime, rule: rule)
            checks += 1
            if wc["expect"] is NSNull {
                if actual != nil { failures.append("\(filename)::wake::\(name): expected nil, got \(String(describing: actual))") }
            } else if actual != (wc["expect"] as! NSNumber).int64Value {
                failures.append("\(filename)::wake::\(name): expected \(wc["expect"]!), got \(String(describing: actual))")
            }
        }
    }

    /// 运行合并向量文件(规则、会话、设置)
    /// filename: 向量文件名,如 merge.json
    public func runMergeFile(_ filename: String) throws {
        let root = try loadJSON(filename)
        let baseRuleDict = root["baseRule"] as! [String: Any]

        for c in (root["ruleCases"] as? [[String: Any]] ?? []) {
            cases += 1
            let name = c["name"] as! String
            let local = (c["local"] as! [[String: Any]]).map { decodeRule(baseRuleDict, override: $0) }
            let remote = (c["remote"] as! [[String: Any]]).map { decodeRule(baseRuleDict, override: $0) }
            let result = mergeRules(local: local, remote: remote)
            assertSubset(try result.map(encodeToDict), expected: c["expect"]!, path: "\(filename).ruleCases::\(name)")
            // 幂等:再合并一次同样的远端数据,结果不变
            let again = mergeRules(local: result, remote: remote)
            checks += 1
            if again != result { failures.append("\(filename).ruleCases::\(name): 重复合并结果不幂等") }
        }

        for c in (root["sessionCases"] as? [[String: Any]] ?? []) {
            cases += 1
            let name = c["name"] as! String
            let local = (c["local"] as! [[String: Any]]).map(decodeSession)
            let remote = (c["remote"] as! [[String: Any]]).map(decodeSession)
            let result = mergeSessions(local: local, remote: remote)
            assertSubset(try result.map(encodeToDict), expected: c["expect"]!, path: "\(filename).sessionCases::\(name)")
            let again = mergeSessions(local: result, remote: remote)
            checks += 1
            if again != result { failures.append("\(filename).sessionCases::\(name): 重复合并结果不幂等") }
        }

        for c in (root["settingsCases"] as? [[String: Any]] ?? []) {
            cases += 1
            let name = c["name"] as! String
            let local = decodeSettings(c["local"] as! [String: Any])
            let remote = decodeSettings(c["remote"] as! [String: Any])
            let actual = try encodeToDict(mergeSettings(local: local, remote: remote))
            assertSubset(actual, expected: c["expect"]!, path: "\(filename).settingsCases::\(name)")
        }
    }

    /// 导出过滤(去掉 ios / harmony 设备本地目标)与跨设备导入校验
    public func runExportAndImportChecks() {
        var rule = FocusConstants.createDefaultRule(id: "r1", deviceId: "d1", now: 100)
        rule.targets = [
            GuardTarget(kind: .web, value: "youtube.com"),
            GuardTarget(kind: .android, value: "com.example.video"),
            GuardTarget(kind: .ios, value: "opaque-ios"),
            GuardTarget(kind: .harmony, value: "opaque-hm"),
        ]
        cases += 1
        expect(stripDeviceLocalTargets([rule])[0].targets.map(\.kind) == [.web, .android], "导出过滤应只留下 web / android 目标")
        expect(rule.targets.count == 4, "导出过滤不应修改原规则")
        expect(isValidImportPayload(ExportPayload(version: 1, rules: [rule])), "合法载荷应通过校验")

        var badRule = rule
        badRule.checkInIntervalMin = 0
        expect(!isValidImportPayload(ExportPayload(version: 1, rules: [badRule])), "checkInIntervalMin 为 0 应被拒绝")
        expect(!isValidImportPayload(ExportPayload(version: 2, rules: [rule])), "未知版本应被拒绝")
    }

    /// 旧版本的限定时长会话读入时丢弃,旧规则里多出来的字段被忽略
    public func runLegacyImportChecks() {
        cases += 1
        let json = """
        {"version":1,"rules":[{"id":"r1","name":"短视频","targets":[],"enabled":true,"mode":"time","defaultDurationMin":15,
        "durationOptionsMin":[5,10,15,30],"lockoutMin":30,"checkInIntervalMin":15,"graceLeaveSec":60,"maxNotDoneCount":3,
        "strictness":"friction","pendingChange":{"patch":{"lockoutMin":0},"effectiveAt":9},
        "deviceId":"d1","schemaVersion":1,"updatedAt":1,"deleted":false}],
        "sessions":[
        {"id":"t1","ruleId":"r1","mode":"time","startedAt":1,"endedAt":2,"deadlineAt":3,"checkIns":[],"status":"expired","deviceId":"d1","schemaVersion":1,"updatedAt":2,"deleted":false},
        {"id":"t2","ruleId":"r1","mode":"time","startedAt":1,"endedAt":2,"deadlineAt":3,"checkIns":[],"status":"ended","deviceId":"d1","schemaVersion":1,"updatedAt":2,"deleted":false},
        {"id":"g1","ruleId":"r1","mode":"goal","goalText":"写完周报初稿","checkInIntervalMin":10,"nextCheckInAt":5,"startedAt":1,"endedAt":2,
         "checkIns":[],"status":"completed","deviceId":"d1","schemaVersion":1,"updatedAt":2,"deleted":false}
        ]}
        """
        do {
            let payload = try JSONDecoder().decode(ExportPayload.self, from: Data(json.utf8))
            expect(payload.rules.count == 1 && payload.rules[0].checkInIntervalMin == 15, "旧规则应当读成普通的目标规则")
            expect(payload.sessions.map(\.id) == ["g1"], "限定时长会话应被丢弃,带目标的旧会话保留,实际: \(payload.sessions.map(\.id))")
            expect(payload.sessions.first?.status == .ended, "completed 应读成 ended")
            expect(isValidImportPayload(payload), "丢弃旧会话后载荷应通过校验")
            let out = String(decoding: try JSONEncoder().encode(payload), as: UTF8.self)
            expect(!out.contains("lockoutMin") && !out.contains("deadlineAt") && !out.contains("\"mode\""), "再导出不应带旧字段")
        } catch {
            expect(false, "导入含旧会话的载荷不应抛错: \(error)")
        }
    }

    // MARK: - 加载与解码

    private func loadJSON(_ name: String) throws -> [String: Any] {
        let data = try Data(contentsOf: dir.appendingPathComponent(name))
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw VectorError.notAnObject(name)
        }
        return obj
    }

    private func expandTarget(_ raw: Any) -> GuardTarget {
        if let str = raw as? String {
            let parts = str.split(separator: ":", maxSplits: 1).map(String.init)
            let kind = TargetKind(rawValue: parts[0])!
            let rest = parts[1]
            if kind == .web, let slash = rest.firstIndex(of: "/") {
                return GuardTarget(kind: kind, value: String(rest[..<slash]), pathPrefix: String(rest[slash...]), addedAt: 0)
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
        return GuardRule(
            id: merged["id"] as! String,
            name: merged["name"] as! String,
            targets: (merged["targets"] as? [Any] ?? []).map(expandTarget),
            enabled: merged["enabled"] as? Bool ?? true,
            checkInIntervalMin: (merged["checkInIntervalMin"] as? NSNumber)?.intValue ?? 15,
            graceLeaveSec: (merged["graceLeaveSec"] as? NSNumber)?.intValue ?? 60,
            maxNotDoneCount: (merged["maxNotDoneCount"] as? NSNumber)?.intValue ?? 3,
            deviceId: merged["deviceId"] as? String ?? "dev-a",
            schemaVersion: (merged["schemaVersion"] as? NSNumber)?.intValue ?? 1,
            updatedAt: (merged["updatedAt"] as? NSNumber)?.int64Value ?? 0,
            deleted: merged["deleted"] as? Bool ?? false
        )
    }

    private func decodeSession(_ d: [String: Any]) -> Session {
        let checkIns = (d["checkIns"] as? [[String: Any]] ?? []).map {
            CheckInRecord(at: ($0["at"] as! NSNumber).int64Value, answer: CheckInAnswer(rawValue: $0["answer"] as! String)!)
        }
        let statusRaw = d["status"] as? String ?? "active"
        let status: SessionStatus
        switch statusRaw {
        case "active": status = .active
        case "ended", "completed", "abandoned": status = .ended
        default: fatalError("unknown status \(statusRaw)")
        }
        return Session(
            id: d["id"] as! String,
            ruleId: d["ruleId"] as? String ?? "r1",
            startedAt: (d["startedAt"] as? NSNumber)?.int64Value ?? 0,
            endedAt: (d["endedAt"] as? NSNumber)?.int64Value,
            goalText: d["goalText"] as? String ?? "写完周报初稿",
            checkInIntervalMin: (d["checkInIntervalMin"] as? NSNumber)?.intValue ?? 10,
            nextCheckInAt: (d["nextCheckInAt"] as? NSNumber)?.int64Value ?? 0,
            awaitingAnswerSince: (d["awaitingAnswerSince"] as? NSNumber)?.int64Value,
            leftAt: (d["leftAt"] as? NSNumber)?.int64Value,
            awayMs: (d["awayMs"] as? NSNumber)?.int64Value,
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
            session: (d["session"] as? [String: Any]).map(decodeSession)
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
        case "usageDue": return .usageDue(at: at)
        default: fatalError("unknown event \(type)")
        }
    }

    private func encodeToDict<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw VectorError.notAnObject(String(describing: T.self))
        }
        return obj
    }

    private func effectToDict(_ effect: FsmEffect) throws -> [String: Any] {
        switch effect {
        case .gate: return ["type": "gate"]
        case .allow: return ["type": "allow"]
        case .promptCheckIn: return ["type": "promptCheckIn"]
        case .suggestLeave: return ["type": "suggestLeave"]
        case .sessionEnded(let s): return ["type": "sessionEnded", "session": try encodeToDict(s)]
        case .rejected(let reason): return ["type": "rejected", "reason": reason.rawValue]
        }
    }

    // MARK: - 子集匹配

    private func expect(_ condition: Bool, _ message: @autoclosure () -> String) {
        checks += 1
        if !condition { failures.append(message()) }
    }

    /// 子集匹配:期望对象的每个键都要匹配,`null` 表示不存在,数组长度必须相同
    private func assertSubset(_ actual: Any?, expected: Any, path: String) {
        if expected is NSNull {
            expect(actual == nil || actual is NSNull, "\(path): expected null/absent, got \(String(describing: actual))")
            return
        }
        if let expDict = expected as? [String: Any] {
            guard let actDict = actual as? [String: Any] else {
                expect(false, "\(path): expected object, got \(String(describing: actual))")
                return
            }
            for (k, v) in expDict {
                if k == "targets", let expTargets = v as? [Any] {
                    let expanded = expTargets.map { try! encodeToDict(expandTarget($0)) }
                    assertSubset(actDict[k], expected: expanded, path: "\(path).\(k)")
                } else {
                    assertSubset(actDict[k], expected: v, path: "\(path).\(k)")
                }
            }
            return
        }
        if let expArr = expected as? [Any] {
            guard let actArr = actual as? [Any] else {
                expect(false, "\(path): expected array, got \(String(describing: actual))")
                return
            }
            expect(actArr.count == expArr.count, "\(path): array length mismatch, expected \(expArr.count), got \(actArr.count)")
            for (i, item) in expArr.enumerated() where i < actArr.count {
                assertSubset(actArr[i], expected: item, path: "\(path)[\(i)]")
            }
            return
        }
        if let expNum = expected as? NSNumber, let actNum = actual as? NSNumber {
            if CFGetTypeID(expNum) == CFBooleanGetTypeID() || CFGetTypeID(actNum) == CFBooleanGetTypeID() {
                expect(expNum.boolValue == actNum.boolValue, "\(path): bool mismatch, expected \(expNum), got \(actNum)")
            } else {
                expect(expNum.int64Value == actNum.int64Value, "\(path): number mismatch, expected \(expNum), got \(actNum)")
            }
            return
        }
        if let expStr = expected as? String, let actStr = actual as? String {
            expect(actStr == expStr, "\(path): string mismatch, expected \(expStr), got \(actStr)")
            return
        }
        expect(false, "\(path): mismatch actual=\(String(describing: actual)) expected=\(expected)")
    }
}

/// 向量加载或编码时的错误
public enum VectorError: Error, CustomStringConvertible {
    case notAnObject(String)

    public var description: String {
        switch self {
        case .notAnObject(let name): return "\(name) 不是 JSON 对象"
        }
    }
}
