import Foundation

// 多来源数据合并与导出过滤。规范见 docs/spec/merge.md。

/// 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜
public func pickNewer<T: SyncMeta>(_ a: T, _ b: T) -> T {
    if a.updatedAt != b.updatedAt {
        return a.updatedAt > b.updatedAt ? a : b
    }
    return a.deviceId >= b.deviceId ? a : b
}

/// 合并规则:按 id 对应,远端更新的整条替换本地,新增的追加在后面
public func mergeRules(local: [GuardRule], remote: [GuardRule]) -> [GuardRule] {
    var result = local
    var indexById: [String: Int] = [:]
    for (i, r) in result.enumerated() {
        indexById[r.id] = i
    }
    for r in remote {
        if let idx = indexById[r.id] {
            result[idx] = pickNewer(result[idx], r)
        } else {
            indexById[r.id] = result.count
            result.append(r)
        }
    }
    return result
}

/// 合并已结束的会话:按 id 取并集,同 id 取较新者,远端进行中会话忽略
public func mergeSessions(local: [Session], remote: [Session]) -> [Session] {
    var result = local
    var indexById: [String: Int] = [:]
    for (i, s) in result.enumerated() {
        indexById[s.id] = i
    }
    for r in remote {
        if r.status == .active { continue }
        if let idx = indexById[r.id] {
            result[idx] = pickNewer(result[idx], r)
        } else {
            indexById[r.id] = result.count
            result.append(r)
        }
    }
    return result
}

/// 合并全局设置:取较新的一份
public func mergeSettings(local: Settings, remote: Settings) -> Settings {
    pickNewer(local, remote)
}

/// 导出时过滤仅本设备的 ios / harmony token,不修改原规则列表
public func stripDeviceLocalTargets(_ rules: [GuardRule]) -> [GuardRule] {
    rules.map { rule in
        var copy = rule
        copy.targets = rule.targets.filter { $0.kind != .ios && $0.kind != .harmony }
        return copy
    }
}
