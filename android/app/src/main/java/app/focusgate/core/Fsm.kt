package app.focusgate.core

import java.time.Instant
import java.time.ZoneOffset

// 会话状态机,纯函数。规范见 docs/spec/session-fsm.md,行为与 Chrome 端 fsm.ts 一致。

/** 按设备时区计算本地日(YYYY-MM-DD) */
fun localDayKey(at: Long, tzOffsetMin: Int): String =
    Instant.ofEpochMilli(at + tzOffsetMin * MINUTE_MS).atZone(ZoneOffset.UTC).toLocalDate().toString()

/** 目标会话允许的询问间隔档位:候选档位中不大于上限的值,加上上限本身 */
fun allowedCheckInOptions(rule: GuardRule): List<Int> {
    val cap = rule.checkInIntervalMin
    return (CHECKIN_OPTIONS_MIN.filter { it <= cap } + cap).distinct().sorted()
}

/** 目标文本去首尾空白后的长度,按 Unicode 码点计数 */
fun goalLength(text: String): Int {
    val trimmed = text.trim()
    return trimmed.codePointCount(0, trimmed.length)
}

private fun touch(session: Session, at: Long, ctx: FsmContext): Session =
    session.copy(updatedAt = at, deviceId = ctx.deviceId)

private fun finish(session: Session, status: SessionStatus, endedAt: Long, at: Long, ctx: FsmContext): Session =
    touch(session.copy(awaitingAnswerSince = null, status = status, endedAt = endedAt), at, ctx)

private fun newSession(
    id: String,
    ruleId: String,
    mode: SessionMode,
    startedAt: Long,
    ctx: FsmContext,
    deadlineAt: Long? = null,
    goalText: String? = null,
    checkInIntervalMin: Int? = null,
    nextCheckInAt: Long? = null,
    emergency: Boolean? = null,
    targetValue: String? = null,
    targetLabel: String? = null,
): Session = Session(
    id = id,
    ruleId = ruleId,
    mode = mode,
    startedAt = startedAt,
    deadlineAt = deadlineAt,
    goalText = goalText,
    checkInIntervalMin = checkInIntervalMin,
    nextCheckInAt = nextCheckInAt,
    emergency = emergency,
    // 空串当作没带,与 Chrome 端一致(跨端测试向量按“没有这个键”比较)
    targetValue = targetValue?.takeIf { it.isNotEmpty() },
    targetLabel = targetLabel?.takeIf { it.isNotEmpty() },
    checkIns = emptyList(),
    status = SessionStatus.ACTIVE,
    deviceId = ctx.deviceId,
    updatedAt = startedAt,
)

/**
 * 回到目标:清除离开标记,把离开的时长记入 awayMs。
 * 离开的这段时间不算使用时间,所以会话的计时整体顺延:时间控制顺延到期时间,
 * 目标会话顺延下一次询问和重复提醒的起点。
 */
private fun resume(s: Session, at: Long, ctx: FsmContext): Session {
    val leftAt = s.leftAt ?: return s
    val away = maxOf(0L, at - leftAt)
    val shifted = if (s.mode == SessionMode.TIME) {
        s.copy(deadlineAt = s.deadlineAt?.plus(away))
    } else {
        s.copy(
            nextCheckInAt = s.nextCheckInAt?.plus(away),
            awaitingAnswerSince = s.awaitingAnswerSince?.plus(away),
        )
    }
    return touch(shifted.copy(leftAt = null, awayMs = (s.awayMs ?: 0L) + away), at, ctx)
}

/**
 * 会话的实际使用时长(毫秒):扣掉离开的时间。已结束的算到 endedAt,
 * 进行中且已离开的算到离开那一刻,否则算到 now。
 */
fun usedMs(s: Session, now: Long): Long {
    val end = s.endedAt ?: s.leftAt ?: now
    return maxOf(0L, end - s.startedAt - (s.awayMs ?: 0L))
}

private class Settled(val runtime: RuleRuntime, val effects: List<FsmEffect>)

/** 把截至 at 已经发生的时间相关转移补上 */
private fun settle(runtime: RuleRuntime, rule: GuardRule, at: Long, ctx: FsmContext): Settled {
    var rt = runtime
    val effects = mutableListOf<FsmEffect>()
    val s = rt.session

    if (s != null && s.status == SessionStatus.ACTIVE) {
        val leaveEnd = s.leftAt?.let { it + rule.graceLeaveSec * 1000L } ?: Long.MAX_VALUE

        if (s.mode == SessionMode.TIME) {
            if (s.leftAt != null) {
                // 离开期间时间暂停,不会到期;只有宽限期结束会让会话结束,结束时刻是离开的那一刻
                if (leaveEnd <= at) {
                    rt = rt.copy(session = null)
                    effects += SessionEndedEffect(finish(s, SessionStatus.ENDED, s.leftAt, at, ctx))
                }
            } else {
                val deadline = s.deadlineAt ?: Long.MAX_VALUE
                if (deadline <= at) {
                    rt = rt.copy(
                        session = null,
                        lockedUntil = if (rule.lockoutMin > 0) deadline + rule.lockoutMin * MINUTE_MS else null,
                    )
                    effects += SessionEndedEffect(finish(s, SessionStatus.EXPIRED, deadline, at, ctx))
                    effects += BlockEffect(BlockReason.EXPIRED)
                }
            }
        } else if (s.leftAt != null) {
            // 离开期间询问计时暂停;宽限期结束会话就结束,结束时刻是离开的那一刻
            if (leaveEnd <= at) {
                rt = rt.copy(session = null)
                effects += SessionEndedEffect(finish(s, SessionStatus.ENDED, s.leftAt, at, ctx))
            }
        } else {
            val nextCheckInAt = s.nextCheckInAt ?: Long.MAX_VALUE
            val awaiting = s.awaitingAnswerSince
            if (awaiting == null && at >= nextCheckInAt) {
                rt = rt.copy(session = touch(s.copy(awaitingAnswerSince = at), at, ctx))
                effects += PromptCheckInEffect
            } else if (awaiting != null && at - awaiting >= CHECKIN_REPROMPT_MS) {
                rt = rt.copy(session = touch(s.copy(awaitingAnswerSince = at), at, ctx))
                effects += PromptCheckInEffect
            }
        }
    }

    val locked = rt.lockedUntil
    if (locked != null && at >= locked) {
        rt = rt.copy(lockedUntil = null)
    }
    return Settled(rt, effects)
}

/** 处理一个事件,返回新的运行态和效果 */
fun step(runtime: RuleRuntime, rule: GuardRule, event: FsmEvent, ctx: FsmContext): FsmResult {
    val at = event.at
    val settled = settle(runtime, rule, at, ctx)
    var rt = settled.runtime
    val effects = settled.effects

    fun reject(reason: RejectReason) = FsmResult(rt, effects + RejectedEffect(reason))
    val isLocked = rt.lockedUntil?.let { it > at } ?: false

    return when (event) {
        is TickEvent -> FsmResult(rt, effects)

        is OpenEvent -> {
            val kept = effects.filter { it !is BlockEffect }
            val session = rt.session
            when {
                isLocked -> FsmResult(rt, kept + BlockEffect(BlockReason.LOCKOUT))
                session != null -> {
                    if (session.leftAt != null) {
                        rt = rt.copy(session = resume(session, at, ctx))
                    }
                    FsmResult(rt, kept + AllowEffect)
                }
                else -> FsmResult(rt, kept + GateEffect)
            }
        }

        is StartTimeEvent -> when {
            isLocked -> reject(RejectReason.LOCKED)
            rt.session != null -> reject(RejectReason.SESSION_ACTIVE)
            rule.mode == RuleMode.GOAL -> reject(RejectReason.MODE_NOT_ALLOWED)
            event.durationMin !in rule.durationOptionsMin -> reject(RejectReason.INVALID_DURATION)
            else -> {
                val session = newSession(
                    id = event.sessionId,
                    ruleId = rule.id,
                    mode = SessionMode.TIME,
                    startedAt = at,
                    ctx = ctx,
                    deadlineAt = at + event.durationMin * MINUTE_MS,
                    targetValue = event.targetValue,
                    targetLabel = event.targetLabel,
                )
                FsmResult(rt.copy(session = session), effects + AllowEffect)
            }
        }

        is StartGoalEvent -> when {
            isLocked -> reject(RejectReason.LOCKED)
            rt.session != null -> reject(RejectReason.SESSION_ACTIVE)
            rule.mode == RuleMode.TIME -> reject(RejectReason.MODE_NOT_ALLOWED)
            goalLength(event.goalText) < GOAL_MIN_LENGTH -> reject(RejectReason.GOAL_TOO_SHORT)
            event.intervalMin !in allowedCheckInOptions(rule) -> reject(RejectReason.INVALID_INTERVAL)
            else -> {
                val session = newSession(
                    id = event.sessionId,
                    ruleId = rule.id,
                    mode = SessionMode.GOAL,
                    startedAt = at,
                    ctx = ctx,
                    goalText = event.goalText.trim(),
                    checkInIntervalMin = event.intervalMin,
                    nextCheckInAt = at + event.intervalMin * MINUTE_MS,
                    targetValue = event.targetValue,
                    targetLabel = event.targetLabel,
                )
                FsmResult(rt.copy(session = session), effects + AllowEffect)
            }
        }

        is AnswerEvent -> {
            val s = rt.session
            if (s == null || s.mode != SessionMode.GOAL || s.awaitingAnswerSince == null) {
                reject(RejectReason.NO_PROMPT)
            } else {
                val checkIns = s.checkIns + CheckInRecord(at, event.answer)
                val base = s.copy(awaitingAnswerSince = null, checkIns = checkIns)

                if (event.answer == CheckInAnswer.DONE || event.answer == CheckInAnswer.GIVE_UP) {
                    val ended = finish(base, SessionStatus.ENDED, at, at, ctx)
                    FsmResult(rt.copy(session = null), effects + SessionEndedEffect(ended))
                } else {
                    val streak = checkIns.takeLastWhile { it.answer == CheckInAnswer.NOT_YET }.size
                    var interval = s.checkInIntervalMin ?: rule.checkInIntervalMin
                    val out = effects.toMutableList()
                    if (streak >= rule.maxNotDoneCount) {
                        out += SuggestLeaveEffect
                        interval = maxOf(ESCALATE_MIN_INTERVAL_MIN, interval / 2)
                    }
                    val next = touch(
                        base.copy(checkInIntervalMin = interval, nextCheckInAt = at + interval * MINUTE_MS),
                        at,
                        ctx,
                    )
                    FsmResult(rt.copy(session = next), out)
                }
            }
        }

        is FinishEvent -> {
            val s = rt.session
            if (s == null || s.mode != SessionMode.GOAL) {
                reject(RejectReason.NO_GOAL_SESSION)
            } else {
                FsmResult(rt.copy(session = null), effects + SessionEndedEffect(finish(s, SessionStatus.ENDED, at, at, ctx)))
            }
        }

        is LeaveEvent -> {
            val s = rt.session
            if (s != null && s.status == SessionStatus.ACTIVE && s.leftAt == null) {
                rt = rt.copy(session = touch(s.copy(leftAt = at), at, ctx))
            }
            FsmResult(rt, effects)
        }

        is ReturnEvent -> {
            val s = rt.session
            if (s != null && s.leftAt != null) {
                rt = rt.copy(session = resume(s, at, ctx))
            }
            FsmResult(rt, effects)
        }

        is EmergencyUnlockEvent -> {
            val limit = emergencyLimitPerDay(rule.strictness)
            if (limit == 0) {
                reject(RejectReason.EMERGENCY_NOT_ALLOWED)
            } else if (rt.lockedUntil == null) {
                reject(RejectReason.NOT_LOCKED)
            } else {
                val today = localDayKey(at, ctx.tzOffsetMin)
                val used = if (rt.emergencyDay == today) rt.emergencyUsed ?: 0 else 0
                if (used >= limit) {
                    reject(RejectReason.EMERGENCY_LIMIT)
                } else {
                    val session = newSession(
                        id = event.sessionId,
                        ruleId = rule.id,
                        mode = SessionMode.TIME,
                        startedAt = at,
                        ctx = ctx,
                        deadlineAt = at + EMERGENCY_UNLOCK_MIN * MINUTE_MS,
                        emergency = true,
                        targetValue = event.targetValue,
                        targetLabel = event.targetLabel,
                    )
                    rt = rt.copy(lockedUntil = null, session = session, emergencyDay = today, emergencyUsed = used + 1)
                    FsmResult(rt, effects + AllowEffect)
                }
            }
        }
    }
}

/** 下一次需要唤醒的时间戳,没有则返回 null */
fun nextWakeAt(runtime: RuleRuntime, rule: GuardRule): Long? {
    val candidates = mutableListOf<Long>()
    val s = runtime.session
    if (s != null && s.status == SessionStatus.ACTIVE) {
        if (s.mode == SessionMode.TIME) {
            // 离开期间时间暂停,不会到期
            if (s.leftAt == null) s.deadlineAt?.let { candidates += it }
        } else if (s.leftAt == null) {
            // 离开期间询问计时暂停
            if (s.awaitingAnswerSince != null) {
                candidates += s.awaitingAnswerSince + CHECKIN_REPROMPT_MS
            } else if (s.nextCheckInAt != null) {
                candidates += s.nextCheckInAt
            }
        }
        s.leftAt?.let { candidates += it + rule.graceLeaveSec * 1000L }
    }
    runtime.lockedUntil?.let { candidates += it }
    return candidates.minOrNull()
}

fun phaseOf(runtime: RuleRuntime, at: Long): RuntimePhase {
    val locked = runtime.lockedUntil
    if (locked != null && locked > at) return RuntimePhase.BLOCKED
    val s = runtime.session
    if (s == null || s.status != SessionStatus.ACTIVE) return RuntimePhase.IDLE
    if (s.mode == SessionMode.TIME) return RuntimePhase.TIME_SESSION
    return if (s.awaitingAnswerSince != null) RuntimePhase.CHECK_IN else RuntimePhase.GOAL_SESSION
}
