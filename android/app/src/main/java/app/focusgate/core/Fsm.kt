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
    touch(session.copy(awaitingAnswerSince = null, closedAt = null, status = status, endedAt = endedAt), at, ctx)

private fun newSession(
    id: String,
    ruleId: String,
    startedAt: Long,
    ctx: FsmContext,
    goalText: String,
    checkInIntervalMin: Int,
    nextCheckInAt: Long,
    targetValue: String? = null,
    targetLabel: String? = null,
): Session = Session(
    id = id,
    ruleId = ruleId,
    startedAt = startedAt,
    goalText = goalText,
    checkInIntervalMin = checkInIntervalMin,
    nextCheckInAt = nextCheckInAt,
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
 * 离开的这段时间不算使用时间,所以会话的计时整体顺延:下一次询问和重复提醒的起点都顺延。
 */
private fun resume(s: Session, at: Long, ctx: FsmContext): Session {
    val leftAt = s.leftAt ?: return s
    val away = maxOf(0L, at - leftAt)
    val shifted = s.copy(
        nextCheckInAt = s.nextCheckInAt + away,
        awaitingAnswerSince = s.awaitingAnswerSince?.plus(away),
    )
    return touch(shifted.copy(leftAt = null, closedAt = null, awayMs = (s.awayMs ?: 0L) + away), at, ctx)
}

/**
 * 离开后会话结束的时刻,没有离开时为无穷大。
 * 默认策略:离开满 graceLeaveSec 就结束;Android 策略(closedGraceMs 不为空):
 * 只有被“收起”连续满 closedGraceMs 才结束,切到别的应用的后台期间不会结束
 */
private fun leaveEndOf(s: Session, graceLeaveSec: Int, closedGraceMs: Long?): Long =
    if (closedGraceMs != null) {
        s.closedAt?.plus(closedGraceMs) ?: Long.MAX_VALUE
    } else {
        s.leftAt?.plus(graceLeaveSec * 1000L) ?: Long.MAX_VALUE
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
        val leaveEnd = leaveEndOf(s, rule.graceLeaveSec, ctx.closedGraceMs)

        if (s.leftAt != null) {
            // 离开期间询问计时暂停;宽限期结束会话就结束,结束时刻是离开的那一刻
            if (leaveEnd <= at) {
                rt = rt.copy(session = null)
                effects += SessionEndedEffect(finish(s, SessionStatus.ENDED, s.leftAt, at, ctx))
            }
        } else {
            val awaiting = s.awaitingAnswerSince
            if (awaiting == null && at >= s.nextCheckInAt) {
                rt = rt.copy(session = touch(s.copy(awaitingAnswerSince = at), at, ctx))
                effects += PromptCheckInEffect
            } else if (awaiting != null && at - awaiting >= CHECKIN_REPROMPT_MS) {
                rt = rt.copy(session = touch(s.copy(awaitingAnswerSince = at), at, ctx))
                effects += PromptCheckInEffect
            }
        }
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

    return when (event) {
        is TickEvent -> FsmResult(rt, effects)

        is OpenEvent -> {
            val session = rt.session
            if (session != null) {
                if (session.leftAt != null) {
                    rt = rt.copy(session = resume(session, at, ctx))
                }
                FsmResult(rt, effects + AllowEffect)
            } else {
                FsmResult(rt, effects + GateEffect)
            }
        }

        is StartGoalEvent -> when {
            rt.session != null -> reject(RejectReason.SESSION_ACTIVE)
            goalLength(event.goalText) < GOAL_MIN_LENGTH -> reject(RejectReason.GOAL_TOO_SHORT)
            event.intervalMin !in allowedCheckInOptions(rule) -> reject(RejectReason.INVALID_INTERVAL)
            else -> {
                val session = newSession(
                    id = event.sessionId,
                    ruleId = rule.id,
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
            if (s == null || s.awaitingAnswerSince == null) {
                reject(RejectReason.NO_PROMPT)
            } else {
                val checkIns = s.checkIns + CheckInRecord(at, event.answer)
                val base = s.copy(awaitingAnswerSince = null, checkIns = checkIns)

                if (event.answer == CheckInAnswer.DONE || event.answer == CheckInAnswer.GIVE_UP) {
                    val ended = finish(base, SessionStatus.ENDED, at, at, ctx)
                    FsmResult(rt.copy(session = null), effects + SessionEndedEffect(ended))
                } else {
                    val streak = checkIns.takeLastWhile { it.answer == CheckInAnswer.NOT_YET }.size
                    if (streak >= FORCE_END_NOT_DONE_COUNT) {
                        val ended = finish(base, SessionStatus.ENDED, at, at, ctx)
                        FsmResult(rt.copy(session = null), effects + SessionEndedEffect(ended))
                    } else {
                        var interval = s.checkInIntervalMin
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
        }

        is FinishEvent -> {
            val s = rt.session
            if (s == null) {
                reject(RejectReason.NO_GOAL_SESSION)
            } else {
                FsmResult(rt.copy(session = null), effects + SessionEndedEffect(finish(s, SessionStatus.ENDED, at, at, ctx)))
            }
        }

        is LeaveEvent -> {
            val s = rt.session
            // “收起”只在 Android 策略下记录,默认策略不读它
            val closed = event.closed && ctx.closedGraceMs != null
            if (s != null && s.status == SessionStatus.ACTIVE) {
                if (s.leftAt == null) {
                    rt = rt.copy(session = touch(s.copy(leftAt = at, closedAt = if (closed) at else null), at, ctx))
                } else if (ctx.closedGraceMs != null && closed != (s.closedAt != null)) {
                    // 已经离开:从后台变为收起时记下起点,从收起变回后台时清除,起点从头算
                    rt = rt.copy(session = touch(s.copy(closedAt = if (closed) at else null), at, ctx))
                }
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
    }
}

/** 下一次需要唤醒的时间戳,没有则返回 null */
fun nextWakeAt(runtime: RuleRuntime, rule: GuardRule, closedGraceMs: Long? = null): Long? {
    val s = runtime.session
    if (s == null || s.status != SessionStatus.ACTIVE) return null
    val candidates = mutableListOf<Long>()
    // 离开期间询问计时暂停
    if (s.leftAt == null) {
        candidates += if (s.awaitingAnswerSince != null) s.awaitingAnswerSince + CHECKIN_REPROMPT_MS else s.nextCheckInAt
    }
    // 已离开才有结束时刻;Android 策略下后台(没被收起)期间没有
    if (s.leftAt != null) {
        val end = leaveEndOf(s, rule.graceLeaveSec, closedGraceMs)
        if (end != Long.MAX_VALUE) candidates += end
    }
    return candidates.minOrNull()
}

fun phaseOf(runtime: RuleRuntime): RuntimePhase {
    val s = runtime.session
    if (s == null || s.status != SessionStatus.ACTIVE) return RuntimePhase.IDLE
    return if (s.awaitingAnswerSince != null) RuntimePhase.CHECK_IN else RuntimePhase.GOAL_SESSION
}
