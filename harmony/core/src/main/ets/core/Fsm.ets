import {
  CHECKIN_OPTIONS_MIN,
  CHECKIN_REPROMPT_MS,
  ESCALATE_MIN_INTERVAL_MIN,
  FORCE_END_NOT_DONE_COUNT,
  GOAL_MIN_LENGTH,
  MINUTE_MS,
  SCHEMA_VERSION,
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

/**
 * 会话的实际使用时长(毫秒):扣掉离开的时间。已结束的算到 endedAt,进行中且已离开的算到离开那一刻,否则算到 now
 * s: 会话
 * now: 当前时间戳
 */
export function usedMs(s: Session, now: number): number {
  const end = s.endedAt ?? s.leftAt ?? now
  return Math.max(0, end - s.startedAt - (s.awayMs ?? 0))
}

/**
 * 复制会话(ArkTS 不支持对象展开),只拷贝已知字段,读入的旧数据里多出来的字段不会被带上
 * s: 会话
 */
export function cloneSession(s: Session): Session {
  const checkIns: CheckInRecord[] = []
  for (const c of s.checkIns) {
    checkIns.push({ at: c.at, answer: c.answer })
  }
  const copy: Session = {
    id: s.id,
    ruleId: s.ruleId,
    startedAt: s.startedAt,
    goalText: s.goalText,
    checkInIntervalMin: s.checkInIntervalMin,
    nextCheckInAt: s.nextCheckInAt,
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
  if (s.awaitingAnswerSince !== undefined) copy.awaitingAnswerSince = s.awaitingAnswerSince
  if (s.leftAt !== undefined) copy.leftAt = s.leftAt
  if (s.awayMs !== undefined) copy.awayMs = s.awayMs
  return copy
}

function cloneRuntime(rt: RuleRuntime): RuleRuntime {
  const copy: RuleRuntime = { ruleId: rt.ruleId }
  if (rt.session !== undefined) copy.session = cloneSession(rt.session)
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

/**
 * 回到目标:清除离开标记,把离开的时长记入 awayMs。
 * 离开的这段时间不算使用时间,所以询问和重复提醒的计时都整体顺延。
 */
function resumeSession(s: Session, at: number, ctx: FsmContext): Session {
  if (s.leftAt === undefined) return cloneSession(s)
  const away = Math.max(0, at - s.leftAt)
  const next = touchSession(s, at, ctx)
  next.leftAt = undefined
  next.awayMs = (s.awayMs ?? 0) + away
  next.nextCheckInAt = s.nextCheckInAt + away
  if (s.awaitingAnswerSince !== undefined) next.awaitingAnswerSince = s.awaitingAnswerSince + away
  return next
}

function settle(runtime: RuleRuntime, rule: GuardRule, at: number, ctx: FsmContext): FsmResult {
  const rt = cloneRuntime(runtime)
  const effects: FsmEffect[] = []
  const s = rt.session

  if (s !== undefined && s.status === 'active') {
    if (s.leftAt !== undefined) {
      // 离开期间询问计时暂停;宽限期结束会话就结束,结束时刻是离开的那一刻
      if (s.leftAt + rule.graceLeaveSec * 1000 <= at) {
        rt.session = undefined
        effects.push({ type: 'sessionEnded', session: finishSession(s, 'ended', s.leftAt, at, ctx) })
      }
    } else if (s.awaitingAnswerSince === undefined && at >= s.nextCheckInAt) {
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

  if (event.type === 'tick') {
    return { runtime: rt, effects }
  }

  if (event.type === 'open') {
    if (rt.session !== undefined) {
      if (rt.session.leftAt !== undefined) {
        rt.session = resumeSession(rt.session, at, ctx)
      }
      effects.push({ type: 'allow' })
      return { runtime: rt, effects }
    }
    effects.push({ type: 'gate' })
    return { runtime: rt, effects }
  }

  if (event.type === 'startGoal') {
    if (rt.session !== undefined) return reject('session_active')
    const goalText = event.goalText ?? ''
    if (goalLength(goalText) < GOAL_MIN_LENGTH) return reject('goal_too_short')
    const intervalMin = event.intervalMin ?? -1
    if (allowedCheckInOptions(rule).indexOf(intervalMin) < 0) return reject('invalid_interval')
    const session: Session = {
      id: event.sessionId ?? '',
      ruleId: rule.id,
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
    if (s === undefined || s.awaitingAnswerSince === undefined || event.answer === undefined) {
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
    if (streak >= FORCE_END_NOT_DONE_COUNT) {
      rt.session = undefined
      effects.push({ type: 'sessionEnded', session: finishSession(next, 'ended', at, at, ctx) })
      return { runtime: rt, effects }
    }
    let interval = next.checkInIntervalMin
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
    if (s === undefined) return reject('no_goal_session')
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

  // usageDue(托管平台):系统确认用量已满。前置 settle 已处理墙钟兜底;已在等待回答或没有会话时幂等无变化
  const s = rt.session
  if (s === undefined || s.status !== 'active' || s.awaitingAnswerSince !== undefined) {
    return { runtime: rt, effects }
  }
  const next = touchSession(s, at, ctx)
  next.awaitingAnswerSince = at
  rt.session = next
  effects.push({ type: 'promptCheckIn' })
  return { runtime: rt, effects }
}

export function nextWakeAt(runtime: RuleRuntime, rule: GuardRule): number | null {
  const s = runtime.session
  if (s === undefined || s.status !== 'active') return null
  // 离开期间询问计时暂停,只有会话结束的时刻
  if (s.leftAt !== undefined) return s.leftAt + rule.graceLeaveSec * 1000
  if (s.awaitingAnswerSince !== undefined) return s.awaitingAnswerSince + CHECKIN_REPROMPT_MS
  return s.nextCheckInAt
}

export function phaseOf(runtime: RuleRuntime): RuntimePhase {
  const s = runtime.session
  if (s === undefined || s.status !== 'active') return 'idle'
  return s.awaitingAnswerSince !== undefined ? 'checkIn' : 'goalSession'
}
