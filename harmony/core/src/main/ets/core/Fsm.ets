import {
  CHECKIN_OPTIONS_MIN,
  CHECKIN_REPROMPT_MS,
  EMERGENCY_UNLOCK_MIN,
  ESCALATE_MIN_INTERVAL_MIN,
  GOAL_MIN_LENGTH,
  MINUTE_MS,
  SCHEMA_VERSION,
  USAGE_SESSION_MAX_MS,
  emergencyLimitPerDay,
} from './Constants'
import {
  CheckInRecord,
  FsmContext,
  FsmEffect,
  FsmEvent,
  FsmResult,
  GuardRule,
  RejectReason,
  RuleRuntime,
  RuntimePhase,
  Session,
  SessionStatus,
} from './Types'

// 会话状态机(ArkTS 严格模式,无对象展开与 any),规范见 docs/spec/session-fsm.md。

export function localDayKey(at: number, tzOffsetMin: number): string {
  return new Date(at + tzOffsetMin * MINUTE_MS).toISOString().slice(0, 10)
}

export function allowedCheckInOptions(rule: GuardRule): number[] {
  const cap = rule.checkInIntervalMin
  const out: number[] = []
  for (const v of CHECKIN_OPTIONS_MIN) {
    if (v <= cap && out.indexOf(v) < 0) out.push(v)
  }
  if (out.indexOf(cap) < 0) out.push(cap)
  out.sort((a, b) => a - b)
  return out
}

export function goalLength(text: string): number {
  const trimmed = text.trim()
  let count = 0
  for (let i = 0; i < trimmed.length; i++) {
    const code = trimmed.charCodeAt(i)
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < trimmed.length) {
      const next = trimmed.charCodeAt(i + 1)
      if (next >= 0xdc00 && next <= 0xdfff) i++
    }
    count++
  }
  return count
}

export function isActiveRule(rule: GuardRule): boolean {
  return rule.enabled && !rule.deleted
}

export function usedMs(s: Session, now: number): number {
  const end = s.endedAt ?? s.leftAt ?? now
  const wall = Math.max(0, end - s.startedAt - (s.awayMs ?? 0))
  // 按使用量计时的会话,系统只累计所选应用的前台使用,不可能超过额度;墙钟里包含没在用的时间,这里按额度封顶
  if (s.usageQuotaMin !== undefined) return Math.min(wall, s.usageQuotaMin * MINUTE_MS)
  return wall
}

function cloneSession(s: Session): Session {
  const checkIns: CheckInRecord[] = []
  for (const c of s.checkIns) {
    checkIns.push({ at: c.at, answer: c.answer })
  }
  const copy: Session = {
    id: s.id,
    ruleId: s.ruleId,
    mode: s.mode,
    startedAt: s.startedAt,
    checkIns,
    status: s.status,
    deviceId: s.deviceId,
    schemaVersion: s.schemaVersion,
    updatedAt: s.updatedAt,
    deleted: s.deleted,
  }
  if (s.targetValue !== undefined) copy.targetValue = s.targetValue
  if (s.targetLabel !== undefined) copy.targetLabel = s.targetLabel
  if (s.endedAt !== undefined) copy.endedAt = s.endedAt
  if (s.deadlineAt !== undefined) copy.deadlineAt = s.deadlineAt
  if (s.goalText !== undefined) copy.goalText = s.goalText
  if (s.checkInIntervalMin !== undefined) copy.checkInIntervalMin = s.checkInIntervalMin
  if (s.nextCheckInAt !== undefined) copy.nextCheckInAt = s.nextCheckInAt
  if (s.awaitingAnswerSince !== undefined) copy.awaitingAnswerSince = s.awaitingAnswerSince
  if (s.leftAt !== undefined) copy.leftAt = s.leftAt
  if (s.awayMs !== undefined) copy.awayMs = s.awayMs
  if (s.emergency !== undefined) copy.emergency = s.emergency
  if (s.usageQuotaMin !== undefined) copy.usageQuotaMin = s.usageQuotaMin
  return copy
}

function cloneRuntime(rt: RuleRuntime): RuleRuntime {
  const copy: RuleRuntime = { ruleId: rt.ruleId }
  if (rt.session !== undefined) copy.session = cloneSession(rt.session)
  if (rt.lockedUntil !== undefined) copy.lockedUntil = rt.lockedUntil
  if (rt.emergencyDay !== undefined) copy.emergencyDay = rt.emergencyDay
  if (rt.emergencyUsed !== undefined) copy.emergencyUsed = rt.emergencyUsed
  return copy
}

function touchSession(s: Session, at: number, ctx: FsmContext): Session {
  const next = cloneSession(s)
  next.updatedAt = at
  next.deviceId = ctx.deviceId
  return next
}

function finishSession(s: Session, status: SessionStatus, endedAt: number, at: number, ctx: FsmContext): Session {
  const next = touchSession(s, at, ctx)
  next.awaitingAnswerSince = undefined
  next.status = status
  next.endedAt = endedAt
  return next
}

function resumeSession(s: Session, at: number, ctx: FsmContext): Session {
  if (s.leftAt === undefined) return cloneSession(s)
  const away = Math.max(0, at - s.leftAt)
  const next = touchSession(s, at, ctx)
  next.leftAt = undefined
  next.awayMs = (s.awayMs ?? 0) + away
  if (s.mode === 'time') {
    if (s.deadlineAt !== undefined) next.deadlineAt = s.deadlineAt + away
  } else {
    if (s.nextCheckInAt !== undefined) next.nextCheckInAt = s.nextCheckInAt + away
    if (s.awaitingAnswerSince !== undefined) next.awaitingAnswerSince = s.awaitingAnswerSince + away
  }
  return next
}

function expireTime(rt: RuleRuntime, s: Session, rule: GuardRule, endedAt: number, at: number, ctx: FsmContext, effects: FsmEffect[]): void {
  rt.session = undefined
  if (rule.lockoutMin > 0) {
    rt.lockedUntil = endedAt + rule.lockoutMin * MINUTE_MS
  } else {
    rt.lockedUntil = undefined
  }
  effects.push({ type: 'sessionEnded', session: finishSession(s, 'expired', endedAt, at, ctx) })
  effects.push({ type: 'block', reason: 'expired' })
}

function settle(runtime: RuleRuntime, rule: GuardRule, at: number, ctx: FsmContext): FsmResult {
  const rt = cloneRuntime(runtime)
  const effects: FsmEffect[] = []
  const s = rt.session

  if (s !== undefined && s.status === 'active') {
    if (s.mode === 'time') {
      if (s.leftAt !== undefined) {
        if (s.leftAt + rule.graceLeaveSec * 1000 <= at) {
          rt.session = undefined
          effects.push({ type: 'sessionEnded', session: finishSession(s, 'ended', s.leftAt, at, ctx) })
        }
      } else if (s.deadlineAt !== undefined && s.deadlineAt <= at) {
        if (s.usageQuotaMin !== undefined) {
          // 按使用量计时:墙钟到点不算用完额度。deadlineAt 只是兜底,到了说明一直没用满,按普通结束,不进冷静期
          rt.session = undefined
          effects.push({ type: 'sessionEnded', session: finishSession(s, 'ended', s.deadlineAt, at, ctx) })
        } else {
          expireTime(rt, s, rule, s.deadlineAt, at, ctx, effects)
        }
      }
    } else if (s.leftAt !== undefined) {
      if (s.leftAt + rule.graceLeaveSec * 1000 <= at) {
        rt.session = undefined
        effects.push({ type: 'sessionEnded', session: finishSession(s, 'ended', s.leftAt, at, ctx) })
      }
    } else {
      if (s.awaitingAnswerSince === undefined && s.nextCheckInAt !== undefined && at >= s.nextCheckInAt) {
        const next = touchSession(s, at, ctx)
        next.awaitingAnswerSince = at
        rt.session = next
        effects.push({ type: 'promptCheckIn' })
      } else if (s.awaitingAnswerSince !== undefined && at - s.awaitingAnswerSince >= CHECKIN_REPROMPT_MS) {
        const next = touchSession(s, at, ctx)
        next.awaitingAnswerSince = at
        rt.session = next
        effects.push({ type: 'promptCheckIn' })
      }
    }
  }

  if (rt.lockedUntil !== undefined && at >= rt.lockedUntil) {
    rt.lockedUntil = undefined
  }
  return { runtime: rt, effects }
}

/**
 * 状态机单步转移(纯函数)
 * runtime: 当前规则运行态
 * rule: 规则配置
 * event: 事件(含托管平台 usageDue)
 * ctx: 设备与时区上下文
 */
export function step(runtime: RuleRuntime, rule: GuardRule, event: FsmEvent, ctx: FsmContext): FsmResult {
  const at = event.at
  const settled = settle(runtime, rule, at, ctx)
  const rt = settled.runtime
  const effects = settled.effects

  const reject = (reason: RejectReason): FsmResult => {
    effects.push({ type: 'rejected', reason })
    return { runtime: rt, effects }
  }
  const isLocked = rt.lockedUntil !== undefined && rt.lockedUntil > at

  if (event.type === 'tick') {
    return { runtime: rt, effects }
  }

  if (event.type === 'open') {
    const kept: FsmEffect[] = []
    for (const e of effects) {
      if (e.type !== 'block') kept.push(e)
    }
    if (isLocked) {
      kept.push({ type: 'block', reason: 'lockout' })
      return { runtime: rt, effects: kept }
    }
    if (rt.session !== undefined) {
      if (rt.session.leftAt !== undefined) {
        rt.session = resumeSession(rt.session, at, ctx)
      }
      kept.push({ type: 'allow' })
      return { runtime: rt, effects: kept }
    }
    kept.push({ type: 'gate' })
    return { runtime: rt, effects: kept }
  }

  if (event.type === 'startTime') {
    if (isLocked) return reject('locked')
    if (rt.session !== undefined) return reject('session_active')
    if (rule.mode === 'goal') return reject('mode_not_allowed')
    const durationMin = event.durationMin ?? -1
    if (rule.durationOptionsMin.indexOf(durationMin) < 0) return reject('invalid_duration')
    const byUsage = event.byUsage === true
    const session: Session = {
      id: event.sessionId ?? '',
      ruleId: rule.id,
      mode: 'time',
      startedAt: at,
      deadlineAt: byUsage ? at + USAGE_SESSION_MAX_MS : at + durationMin * MINUTE_MS,
      checkIns: [],
      status: 'active',
      deviceId: ctx.deviceId,
      schemaVersion: SCHEMA_VERSION,
      updatedAt: at,
      deleted: false,
    }
    if (byUsage) session.usageQuotaMin = durationMin
    if (event.targetValue && event.targetValue.length > 0) session.targetValue = event.targetValue
    if (event.targetLabel && event.targetLabel.length > 0) session.targetLabel = event.targetLabel
    rt.session = session
    effects.push({ type: 'allow' })
    return { runtime: rt, effects }
  }

  if (event.type === 'startGoal') {
    if (isLocked) return reject('locked')
    if (rt.session !== undefined) return reject('session_active')
    if (rule.mode === 'time') return reject('mode_not_allowed')
    const goalText = event.goalText ?? ''
    if (goalLength(goalText) < GOAL_MIN_LENGTH) return reject('goal_too_short')
    const intervalMin = event.intervalMin ?? -1
    if (allowedCheckInOptions(rule).indexOf(intervalMin) < 0) return reject('invalid_interval')
    const session: Session = {
      id: event.sessionId ?? '',
      ruleId: rule.id,
      mode: 'goal',
      startedAt: at,
      goalText: goalText.trim(),
      checkInIntervalMin: intervalMin,
      nextCheckInAt: at + intervalMin * MINUTE_MS,
      checkIns: [],
      status: 'active',
      deviceId: ctx.deviceId,
      schemaVersion: SCHEMA_VERSION,
      updatedAt: at,
      deleted: false,
    }
    if (event.targetValue && event.targetValue.length > 0) session.targetValue = event.targetValue
    if (event.targetLabel && event.targetLabel.length > 0) session.targetLabel = event.targetLabel
    rt.session = session
    effects.push({ type: 'allow' })
    return { runtime: rt, effects }
  }

  if (event.type === 'answer') {
    const s = rt.session
    if (s === undefined || s.mode !== 'goal' || s.awaitingAnswerSince === undefined || event.answer === undefined) {
      return reject('no_prompt')
    }
    const next = cloneSession(s)
    next.awaitingAnswerSince = undefined
    next.checkIns.push({ at, answer: event.answer })

    if (event.answer === 'done' || event.answer === 'giveUp') {
      rt.session = undefined
      effects.push({ type: 'sessionEnded', session: finishSession(next, 'ended', at, at, ctx) })
      return { runtime: rt, effects }
    }

    let streak = 0
    for (let i = next.checkIns.length - 1; i >= 0 && next.checkIns[i].answer === 'notYet'; i--) {
      streak++
    }
    let interval = next.checkInIntervalMin ?? rule.checkInIntervalMin
    if (streak >= rule.maxNotDoneCount) {
      effects.push({ type: 'suggestLeave' })
      interval = Math.max(ESCALATE_MIN_INTERVAL_MIN, Math.floor(interval / 2))
    }
    next.checkInIntervalMin = interval
    next.nextCheckInAt = at + interval * MINUTE_MS
    rt.session = touchSession(next, at, ctx)
    return { runtime: rt, effects }
  }

  if (event.type === 'finish') {
    const s = rt.session
    if (s === undefined || s.mode !== 'goal') return reject('no_goal_session')
    rt.session = undefined
    effects.push({ type: 'sessionEnded', session: finishSession(s, 'ended', at, at, ctx) })
    return { runtime: rt, effects }
  }

  if (event.type === 'leave') {
    const s = rt.session
    if (s !== undefined && s.status === 'active' && s.leftAt === undefined) {
      const next = touchSession(s, at, ctx)
      next.leftAt = at
      rt.session = next
    }
    return { runtime: rt, effects }
  }

  if (event.type === 'return') {
    const s = rt.session
    if (s !== undefined && s.leftAt !== undefined) {
      rt.session = resumeSession(s, at, ctx)
    }
    return { runtime: rt, effects }
  }

  if (event.type === 'emergencyUnlock') {
    const limit = emergencyLimitPerDay(rule.strictness)
    if (limit === 0) return reject('emergency_not_allowed')
    if (rt.lockedUntil === undefined) return reject('not_locked')
    const today = localDayKey(at, ctx.tzOffsetMin)
    const used = rt.emergencyDay === today ? (rt.emergencyUsed ?? 0) : 0
    if (used >= limit) return reject('emergency_limit')
    const session: Session = {
      id: event.sessionId ?? '',
      ruleId: rule.id,
      mode: 'time',
      startedAt: at,
      deadlineAt: at + EMERGENCY_UNLOCK_MIN * MINUTE_MS,
      emergency: true,
      checkIns: [],
      status: 'active',
      deviceId: ctx.deviceId,
      schemaVersion: SCHEMA_VERSION,
      updatedAt: at,
      deleted: false,
    }
    if (event.targetValue && event.targetValue.length > 0) session.targetValue = event.targetValue
    if (event.targetLabel && event.targetLabel.length > 0) session.targetLabel = event.targetLabel
    rt.lockedUntil = undefined
    rt.session = session
    rt.emergencyDay = today
    rt.emergencyUsed = used + 1
    effects.push({ type: 'allow' })
    return { runtime: rt, effects }
  }

  // usageDue: 前置 settle 已处理 at >= deadlineAt 延迟结算(endedAt = min(at, deadlineAt))
  const s = rt.session
  if (s === undefined || s.status !== 'active') {
    return { runtime: rt, effects }
  }
  if (s.mode === 'time') {
    expireTime(rt, s, rule, at, at, ctx, effects)
    return { runtime: rt, effects }
  }
  if (s.awaitingAnswerSince === undefined) {
    const next = touchSession(s, at, ctx)
    next.awaitingAnswerSince = at
    rt.session = next
    effects.push({ type: 'promptCheckIn' })
  }
  return { runtime: rt, effects }
}

export function nextWakeAt(runtime: RuleRuntime, rule: GuardRule): number | null {
  const candidates: number[] = []
  const s = runtime.session
  if (s !== undefined && s.status === 'active') {
    if (s.mode === 'time') {
      if (s.deadlineAt !== undefined && s.leftAt === undefined) candidates.push(s.deadlineAt)
    } else if (s.leftAt === undefined) {
      if (s.awaitingAnswerSince !== undefined) candidates.push(s.awaitingAnswerSince + CHECKIN_REPROMPT_MS)
      else if (s.nextCheckInAt !== undefined) candidates.push(s.nextCheckInAt)
    }
    if (s.leftAt !== undefined) candidates.push(s.leftAt + rule.graceLeaveSec * 1000)
  }
  if (runtime.lockedUntil !== undefined) candidates.push(runtime.lockedUntil)
  if (candidates.length === 0) return null
  let earliest = candidates[0]
  for (let i = 1; i < candidates.length; i++) {
    if (candidates[i] < earliest) earliest = candidates[i]
  }
  return earliest
}

export function phaseOf(runtime: RuleRuntime, at: number): RuntimePhase {
  if (runtime.lockedUntil !== undefined && runtime.lockedUntil > at) return 'blocked'
  const s = runtime.session
  if (s === undefined || s.status !== 'active') return 'idle'
  if (s.mode === 'time') return 'timeSession'
  return s.awaitingAnswerSince !== undefined ? 'checkIn' : 'goalSession'
}
