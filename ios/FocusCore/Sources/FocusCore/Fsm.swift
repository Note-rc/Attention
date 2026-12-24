import Foundation

// 会话状态机,纯函数。规范见 docs/spec/session-fsm.md(含托管平台 usageDue 约定)。

/// 按设备时区计算本地日(YYYY-MM-DD)
/// at: 毫秒时间戳
/// tzOffsetMin: 设备时区相对 UTC 的偏移分钟数
public func localDayKey(at: Int64, tzOffsetMin: Int) -> String {
    let shiftedSeconds = Double(at + Int64(tzOffsetMin) * FocusConstants.minuteMs) / 1000.0
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    let comps = calendar.dateComponents([.year, .month, .day], from: Date(timeIntervalSince1970: shiftedSeconds))
    return String(format: "%04d-%02d-%02d", comps.year ?? 1970, comps.month ?? 1, comps.day ?? 1)
}

/// 允许的询问间隔档位:候选档位中不大于上限的值,加上上限本身
public func allowedCheckInOptions(rule: GuardRule) -> [Int] {
    let cap = rule.checkInIntervalMin
    var set = Set(FocusConstants.checkInOptionsMin.filter { $0 <= cap })
    set.insert(cap)
    return set.sorted()
}

/// 目标文本去首尾空白后的长度,按 Unicode 码点计数
public func goalLength(_ text: String) -> Int {
    text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.count
}

/// 规则是否处于生效状态(启用且未删除)
public func isActiveRule(_ rule: GuardRule) -> Bool {
    rule.enabled && !rule.deleted
}

/// 会话实际使用时长(毫秒):扣掉离开时间
public func usedMs(_ session: Session, now: Int64) -> Int64 {
    let end = session.endedAt ?? session.leftAt ?? now
    return max(0, end - session.startedAt - (session.awayMs ?? 0))
}

private func nonEmpty(_ value: String?) -> String? {
    guard let v = value, !v.isEmpty else { return nil }
    return v
}

private func touch(_ session: Session, at: Int64, ctx: FsmContext) -> Session {
    var next = session
    next.updatedAt = at
    next.deviceId = ctx.deviceId
    return next
}

private func finishSession(
    _ session: Session,
    status: SessionStatus,
    endedAt: Int64,
    at: Int64,
    ctx: FsmContext
) -> Session {
    var next = session
    next.awaitingAnswerSince = nil
    next.status = status
    next.endedAt = endedAt
    return touch(next, at: at, ctx: ctx)
}

/// 回到目标:清除离开标记,把离开的时长记入 awayMs。
/// 离开的这段时间不算使用时间,所以询问和重复提醒的计时都整体顺延。
private func resumeSession(_ session: Session, at: Int64, ctx: FsmContext) -> Session {
    guard let leftAt = session.leftAt else { return session }
    let away = max(0, at - leftAt)
    var next = session
    next.leftAt = nil
    next.awayMs = (session.awayMs ?? 0) + away
    next.nextCheckInAt = session.nextCheckInAt + away
    if let awaiting = session.awaitingAnswerSince {
        next.awaitingAnswerSince = awaiting + away
    }
    return touch(next, at: at, ctx: ctx)
}

private func settle(
    runtime: RuleRuntime,
    rule: GuardRule,
    at: Int64,
    ctx: FsmContext
) -> (RuleRuntime, [FsmEffect]) {
    var rt = runtime
    var effects: [FsmEffect] = []

    if let s = rt.session, s.status == .active {
        if let leftAt = s.leftAt {
            // 离开期间询问计时暂停;宽限期结束会话就结束,结束时刻是离开的那一刻
            let leaveEnd = leftAt + Int64(rule.graceLeaveSec) * 1000
            if leaveEnd <= at {
                rt.session = nil
                effects.append(.sessionEnded(session: finishSession(s, status: .ended, endedAt: leftAt, at: at, ctx: ctx)))
            }
        } else if s.awaitingAnswerSince == nil, at >= s.nextCheckInAt {
            var updated = s
            updated.awaitingAnswerSince = at
            rt.session = touch(updated, at: at, ctx: ctx)
            effects.append(.promptCheckIn)
        } else if let awaiting = s.awaitingAnswerSince, at - awaiting >= FocusConstants.checkInRepromptMs {
            var updated = s
            updated.awaitingAnswerSince = at
            rt.session = touch(updated, at: at, ctx: ctx)
            effects.append(.promptCheckIn)
        }
    }
    return (rt, effects)
}

/// 处理一个事件,返回新的运行态和效果
/// runtime: 规则当前运行态
/// rule: 规则配置
/// event: 状态机事件
/// ctx: 设备与时区上下文
public func step(
    runtime: RuleRuntime,
    rule: GuardRule,
    event: FsmEvent,
    ctx: FsmContext
) -> FsmResult {
    let at = event.at
    var (rt, effects) = settle(runtime: runtime, rule: rule, at: at, ctx: ctx)

    func reject(_ reason: RejectReason) -> FsmResult {
        FsmResult(runtime: rt, effects: effects + [.rejected(reason: reason)])
    }

    switch event {
    case .tick:
        return FsmResult(runtime: rt, effects: effects)

    case .open:
        if let s = rt.session {
            if s.leftAt != nil {
                rt.session = resumeSession(s, at: at, ctx: ctx)
            }
            return FsmResult(runtime: rt, effects: effects + [.allow])
        }
        return FsmResult(runtime: rt, effects: effects + [.gate])

    case .startGoal(_, let sessionId, let goalText, let intervalMin, let targetValue, let targetLabel):
        if rt.session != nil { return reject(.sessionActive) }
        if goalLength(goalText) < FocusConstants.goalMinLength { return reject(.goalTooShort) }
        if !allowedCheckInOptions(rule: rule).contains(intervalMin) { return reject(.invalidInterval) }
        let session = Session(
            id: sessionId,
            ruleId: rule.id,
            startedAt: at,
            goalText: goalText.trimmingCharacters(in: .whitespacesAndNewlines),
            checkInIntervalMin: intervalMin,
            nextCheckInAt: at + Int64(intervalMin) * FocusConstants.minuteMs,
            targetValue: nonEmpty(targetValue),
            targetLabel: nonEmpty(targetLabel),
            checkIns: [],
            status: .active,
            deviceId: ctx.deviceId,
            schemaVersion: FocusConstants.schemaVersion,
            updatedAt: at,
            deleted: false
        )
        rt.session = session
        return FsmResult(runtime: rt, effects: effects + [.allow])

    case .answer(_, let answer):
        guard let s = rt.session, s.awaitingAnswerSince != nil else {
            return reject(.noPrompt)
        }
        var updated = s
        updated.awaitingAnswerSince = nil
        updated.checkIns.append(CheckInRecord(at: at, answer: answer))

        if answer == .done || answer == .giveUp {
            let ended = finishSession(updated, status: .ended, endedAt: at, at: at, ctx: ctx)
            rt.session = nil
            return FsmResult(runtime: rt, effects: effects + [.sessionEnded(session: ended)])
        }

        var streak = 0
        for rec in updated.checkIns.reversed() {
            if rec.answer == .notYet { streak += 1 } else { break }
        }
        if streak >= FocusConstants.forceEndNotDoneCount {
            let ended = finishSession(updated, status: .ended, endedAt: at, at: at, ctx: ctx)
            rt.session = nil
            return FsmResult(runtime: rt, effects: effects + [.sessionEnded(session: ended)])
        }
        var interval = updated.checkInIntervalMin
        var out = effects
        if streak >= rule.maxNotDoneCount {
            out.append(.suggestLeave)
            interval = max(FocusConstants.escalateMinIntervalMin, interval / 2)
        }
        updated.checkInIntervalMin = interval
        updated.nextCheckInAt = at + Int64(interval) * FocusConstants.minuteMs
        rt.session = touch(updated, at: at, ctx: ctx)
        return FsmResult(runtime: rt, effects: out)

    case .finish:
        guard let s = rt.session else { return reject(.noGoalSession) }
        let ended = finishSession(s, status: .ended, endedAt: at, at: at, ctx: ctx)
        rt.session = nil
        return FsmResult(runtime: rt, effects: effects + [.sessionEnded(session: ended)])

    case .leave:
        if var s = rt.session, s.status == .active, s.leftAt == nil {
            s.leftAt = at
            rt.session = touch(s, at: at, ctx: ctx)
        }
        return FsmResult(runtime: rt, effects: effects)

    case .return:
        if let s = rt.session, s.leftAt != nil {
            rt.session = resumeSession(s, at: at, ctx: ctx)
        }
        return FsmResult(runtime: rt, effects: effects)

    case .usageDue:
        // 托管平台:系统确认用量已满。前置 settle 已处理墙钟兜底;已在等待回答或没有会话时幂等无变化
        guard let s = rt.session, s.status == .active, s.awaitingAnswerSince == nil else {
            return FsmResult(runtime: rt, effects: effects)
        }
        var updated = s
        updated.awaitingAnswerSince = at
        rt.session = touch(updated, at: at, ctx: ctx)
        return FsmResult(runtime: rt, effects: effects + [.promptCheckIn])
    }
}

/// 下一次需要唤醒的时间戳,没有则返回 nil
public func nextWakeAt(runtime: RuleRuntime, rule: GuardRule) -> Int64? {
    guard let s = runtime.session, s.status == .active else { return nil }
    var candidates: [Int64] = []
    if let leftAt = s.leftAt {
        // 离开期间询问计时暂停,只有会话结束的时刻
        candidates.append(leftAt + Int64(rule.graceLeaveSec) * 1000)
    } else if let awaiting = s.awaitingAnswerSince {
        candidates.append(awaiting + FocusConstants.checkInRepromptMs)
    } else {
        candidates.append(s.nextCheckInAt)
    }
    return candidates.min()
}

/// 运行态对应的界面阶段
public func phaseOf(runtime: RuleRuntime) -> RuntimePhase {
    guard let s = runtime.session, s.status == .active else { return .idle }
    return s.awaitingAnswerSince != nil ? .checkIn : .goalSession
}
