import Foundation

// 多来源数据合并与导出过滤。规范见 docs/spec/merge.md。

/// 取较新者:updatedAt 大者胜,相同则 deviceId 字典序大者胜
public func pickNewer<T: SyncMeta>(_ a: T, _ b: T) -> T {
    if a.updatedAt != b.updatedAt {
        return a.updatedAt > b.updatedAt ? a : b
    }
    return a.deviceId >= b.deviceId ? a : b
}

/// 设备本地目标:iOS / 鸿蒙的不透明 token,只在生成它的设备上有意义,不随导出和合并流转
private func isDeviceLocal(_ target: GuardTarget) -> Bool {
    target.kind == .ios || target.kind == .harmony
}

/// 丢弃规则里的设备本地目标
private func withoutDeviceLocalTargets(_ rule: GuardRule) -> GuardRule {
    var copy = rule
    copy.targets = rule.targets.filter { !isDeviceLocal($0) }
    return copy
}

/// 远端规则是否胜出:与 pickNewer(local, remote) 选中 remote 等价(完全相同取本地)
private func remoteWins(local: GuardRule, remote: GuardRule) -> Bool {
    if local.updatedAt != remote.updatedAt { return remote.updatedAt > local.updatedAt }
    return remote.deviceId > local.deviceId
}

/// 远端规则胜出:整条替换,但本地的设备本地目标接在后面保留(远端是墓碑则不保留)
private func adoptRemoteRule(local: GuardRule, remote: GuardRule) -> GuardRule {
    var copy = withoutDeviceLocalTargets(remote)
    if !remote.deleted {
        copy.targets += local.targets.filter { isDeviceLocal($0) }
    }
    return copy
}

/// 合并规则:按 id 对应,远端更新的整条替换本地,新增的追加在后面
/// 设备本地目标(ios / harmony)永远以本地为准:远端携带的丢弃,远端胜出整条替换时保留本地的
public func mergeRules(local: [GuardRule], remote: [GuardRule]) -> [GuardRule] {
    var result = local
    var indexById: [String: Int] = [:]
    for (i, r) in result.enumerated() {
        indexById[r.id] = i
    }
    for r in remote {
        if let idx = indexById[r.id] {
            if remoteWins(local: result[idx], remote: r) {
                result[idx] = adoptRemoteRule(local: result[idx], remote: r)
            }
        } else {
            indexById[r.id] = result.count
            result.append(withoutDeviceLocalTargets(r))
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
