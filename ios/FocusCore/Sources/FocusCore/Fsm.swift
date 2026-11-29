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

/// 目标会话允许的询问间隔档位:候选档位中不大于上限的值,加上上限本身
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

private func resumeSession(_ session: Session, at: Int64, ctx: FsmContext) -> Session {
    guard let leftAt = session.leftAt else { return session }
    let away = max(0, at - leftAt)
    var next = session
    next.leftAt = nil
    next.awayMs = (session.awayMs ?? 0) + away
    if session.mode == .time {
        if let deadline = session.deadlineAt {
            next.deadlineAt = deadline + away
        }
    } else {
        if let nextCheck = session.nextCheckInAt {
            next.nextCheckInAt = nextCheck + away
        }
        if let awaiting = session.awaitingAnswerSince {
            next.awaitingAnswerSince = awaiting + away
        }
    }
    return touch(next, at: at, ctx: ctx)
}

private func expireTimeSession(
    runtime: RuleRuntime,
    session: Session,
    rule: GuardRule,
    endedAt: Int64,
    at: Int64,
    ctx: FsmContext
) -> (RuleRuntime, [FsmEffect]) {
    var rt = runtime
    rt.session = nil
    if rule.lockoutMin > 0 {
        rt.lockedUntil = endedAt + Int64(rule.lockoutMin) * FocusConstants.minuteMs
    } else {
        rt.lockedUntil = nil
    }
    let ended = finishSession(session, status: .expired, endedAt: endedAt, at: at, ctx: ctx)
    return (rt, [.sessionEnded(session: ended), .block(reason: .expired)])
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
        if s.mode == .time {
            if let leftAt = s.leftAt {
                let leaveEnd = leftAt + Int64(rule.graceLeaveSec) * 1000
                if leaveEnd <= at {
                    rt.session = nil
                    effects.append(.sessionEnded(session: finishSession(s, status: .ended, endedAt: leftAt, at: at, ctx: ctx)))
                }
            } else if let deadline = s.deadlineAt, deadline <= at {
                let (nextRt, expEffects) = expireTimeSession(runtime: rt, session: s, rule: rule, endedAt: deadline, at: at, ctx: ctx)
                rt = nextRt
                effects.append(contentsOf: expEffects)
            }
        } else if let leftAt = s.leftAt {
            let leaveEnd = leftAt + Int64(rule.graceLeaveSec) * 1000
            if leaveEnd <= at {
                rt.session = nil
                effects.append(.sessionEnded(session: finishSession(s, status: .ended, endedAt: leftAt, at: at, ctx: ctx)))
            }
        } else {
            if s.awaitingAnswerSince == nil, let nextCheck = s.nextCheckInAt, at >= nextCheck {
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
    }

    if let lockedUntil = rt.lockedUntil, at >= lockedUntil {
        rt.lockedUntil = nil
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

    let isLocked = (rt.lockedUntil ?? Int64.min) > at

    switch event {
    case .tick:
        return FsmResult(runtime: rt, effects: effects)

    case .open:
        let kept = effects.filter {
            if case .block = $0 { return false }
            return true
        }
        if isLocked {
            return FsmResult(runtime: rt, effects: kept + [.block(reason: .lockout)])
        }
        if let s = rt.session {
            if s.leftAt != nil {
                rt.session = resumeSession(s, at: at, ctx: ctx)
            }
            return FsmResult(runtime: rt, effects: kept + [.allow])
        }
        return FsmResult(runtime: rt, effects: kept + [.gate])

    case .startTime(_, let sessionId, let durationMin, let targetValue, let targetLabel):
        if isLocked { return reject(.locked) }
        if rt.session != nil { return reject(.sessionActive) }
        if rule.mode == .goal { return reject(.modeNotAllowed) }
        if !rule.durationOptionsMin.contains(durationMin) { return reject(.invalidDuration) }
        let session = Session(
            id: sessionId,
            ruleId: rule.id,
            mode: .time,
            startedAt: at,
            deadlineAt: at + Int64(durationMin) * FocusConstants.minuteMs,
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

    case .startGoal(_, let sessionId, let goalText, let intervalMin, let targetValue, let targetLabel):
        if isLocked { return reject(.locked) }
        if rt.session != nil { return reject(.sessionActive) }
        if rule.mode == .time { return reject(.modeNotAllowed) }
        if goalLength(goalText) < FocusConstants.goalMinLength { return reject(.goalTooShort) }
        if !allowedCheckInOptions(rule: rule).contains(intervalMin) { return reject(.invalidInterval) }
        let session = Session(
            id: sessionId,
            ruleId: rule.id,
            mode: .goal,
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
        guard let s = rt.session, s.mode == .goal, s.awaitingAnswerSince != nil else {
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
        var interval = updated.checkInIntervalMin ?? rule.checkInIntervalMin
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
        guard let s = rt.session, s.mode == .goal else { return reject(.noGoalSession) }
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

    case .emergencyUnlock(_, let sessionId, let targetValue, let targetLabel):
        let limit = FocusConstants.emergencyLimitPerDay(rule.strictness)
        if limit == 0 { return reject(.emergencyNotAllowed) }
        if rt.lockedUntil == nil { return reject(.notLocked) }
        let today = localDayKey(at: at, tzOffsetMin: ctx.tzOffsetMin)
        let used = rt.emergencyDay == today ? (rt.emergencyUsed ?? 0) : 0
        if used >= limit { return reject(.emergencyLimit) }
        let session = Session(
            id: sessionId,
            ruleId: rule.id,
            mode: .time,
            startedAt: at,
            deadlineAt: at + Int64(FocusConstants.emergencyUnlockMin) * FocusConstants.minuteMs,
            emergency: true,
            targetValue: nonEmpty(targetValue),
            targetLabel: nonEmpty(targetLabel),
            checkIns: [],
            status: .active,
            deviceId: ctx.deviceId,
            schemaVersion: FocusConstants.schemaVersion,
            updatedAt: at,
            deleted: false
        )
        rt.lockedUntil = nil
        rt.session = session
        rt.emergencyDay = today
        rt.emergencyUsed = used + 1
        return FsmResult(runtime: rt, effects: effects + [.allow])

    case .usageDue:
        // 前置 settle 已处理 at >= deadlineAt 的延迟结算(等价于 endedAt = min(at, deadlineAt))
        guard let s = rt.session, s.status == .active else {
            return FsmResult(runtime: rt, effects: effects)
        }
        if s.mode == .time {
            let (nextRt, expEffects) = expireTimeSession(runtime: rt, session: s, rule: rule, endedAt: at, at: at, ctx: ctx)
            return FsmResult(runtime: nextRt, effects: effects + expEffects)
        }
        if s.awaitingAnswerSince == nil {
            var updated = s
            updated.awaitingAnswerSince = at
            rt.session = touch(updated, at: at, ctx: ctx)
            return FsmResult(runtime: rt, effects: effects + [.promptCheckIn])
        }
        return FsmResult(runtime: rt, effects: effects)
    }
}

/// 下一次需要唤醒的时间戳,没有则返回 nil
public func nextWakeAt(runtime: RuleRuntime, rule: GuardRule) -> Int64? {
    var candidates: [Int64] = []
    if let s = runtime.session, s.status == .active {
        if s.mode == .time {
            if let deadline = s.deadlineAt, s.leftAt == nil {
                candidates.append(deadline)
            }
        } else if s.leftAt == nil {
            if let awaiting = s.awaitingAnswerSince {
                candidates.append(awaiting + FocusConstants.checkInRepromptMs)
            } else if let nextCheck = s.nextCheckInAt {
                candidates.append(nextCheck)
            }
        }
        if let leftAt = s.leftAt {
            candidates.append(leftAt + Int64(rule.graceLeaveSec) * 1000)
        }
    }
    if let lockedUntil = runtime.lockedUntil {
        candidates.append(lockedUntil)
    }
    return candidates.min()
}

/// 运行态在 at 时刻对应的界面阶段
public func phaseOf(runtime: RuleRuntime, at: Int64) -> RuntimePhase {
    if let lockedUntil = runtime.lockedUntil, lockedUntil > at { return .blocked }
    guard let s = runtime.session, s.status == .active else { return .idle }
    if s.mode == .time { return .timeSession }
    return s.awaitingAnswerSince != nil ? .checkIn : .goalSession
}
