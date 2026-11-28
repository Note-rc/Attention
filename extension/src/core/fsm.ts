import {
  CHECKIN_OPTIONS_MIN,
  CHECKIN_REPROMPT_MS,
  EMERGENCY_LIMIT_PER_DAY,
  EMERGENCY_UNLOCK_MIN,
  ESCALATE_MIN_INTERVAL_MIN,
  GOAL_MIN_LENGTH,
  MINUTE_MS,
  SCHEMA_VERSION,
} from './constants'
import type {
  FsmContext,
  FsmEffect,
  FsmEvent,
  FsmResult,
  GuardRule,
  RejectReason,
  RuleRuntime,
  Session,
  SessionTarget,
} from './types'

// 会话状态机,纯函数。规范见 docs/spec/session-fsm.md。

/** 按设备时区计算本地日(YYYY-MM-DD) */
export function localDayKey(at: number, tzOffsetMin: number): string {
  return new Date(at + tzOffsetMin * MINUTE_MS).toISOString().slice(0, 10)
}

/** 目标会话允许的询问间隔档位:候选档位中不大于上限的值,加上上限本身 */
export function allowedCheckInOptions(rule: GuardRule): number[] {
  const cap = rule.checkInIntervalMin
  const set = new Set<number>(CHECKIN_OPTIONS_MIN.filter((v) => v <= cap))
  set.add(cap)
  return [...set].sort((a, b) => a - b)
}

/** 目标文本去首尾空白后的长度,按 Unicode 码点计数 */
export function goalLength(text: string): number {
  return [...text.trim()].length
}

function omit<T extends object, K extends keyof T>(obj: T, key: K): Omit<T, K> {
  const { [key]: _removed, ...rest } = obj
  return rest
}

function touch(session: Session, at: number, ctx: FsmContext): Session {
  return { ...session, updatedAt: at, deviceId: ctx.deviceId }
}

function finish(
  session: Session,
  status: Session['status'],
  endedAt: number,
  at: number,
  ctx: FsmContext,
): Session {
  return touch({ ...omit(session, 'awaitingAnswerSince'), status, endedAt }, at, ctx)
}

/** 会话里记录触发它的目标,没有时不写字段(保持与旧数据同形) */
function targetFields(event: SessionTarget): SessionTarget {
  return {
    ...(event.targetValue ? { targetValue: event.targetValue } : {}),
    ...(event.targetLabel ? { targetLabel: event.targetLabel } : {}),
  }
}

function withoutSession(rt: RuleRuntime): RuleRuntime {
  return omit(rt, 'session')
}

function newSession(
  base: Pick<Session, 'id' | 'ruleId' | 'mode' | 'startedAt'> & Partial<Session>,
  ctx: FsmContext,
): Session {
  return {
    checkIns: [],
    status: 'active',
    deviceId: ctx.deviceId,
    schemaVersion: SCHEMA_VERSION,
    updatedAt: base.startedAt,
    deleted: false,
    ...base,
  }
}

/**
 * 回到目标:清除离开标记,把离开的时长记入 awayMs。
 * 离开的这段时间不算使用时间,所以会话的计时整体顺延:时间控制顺延到期时间,
 * 目标会话顺延下一次询问和重复提醒的起点。
 */
function resume(s: Session, at: number, ctx: FsmContext): Session {
  if (s.leftAt === undefined) return s
  const away = Math.max(0, at - s.leftAt)
  const next: Session = { ...omit(s, 'leftAt'), awayMs: (s.awayMs ?? 0) + away }
  if (s.mode === 'time') {
    if (s.deadlineAt !== undefined) next.deadlineAt = s.deadlineAt + away
  } else {
    if (s.nextCheckInAt !== undefined) next.nextCheckInAt = s.nextCheckInAt + away
    if (s.awaitingAnswerSince !== undefined) next.awaitingAnswerSince = s.awaitingAnswerSince + away
  }
  return touch(next, at, ctx)
}

/**
 * 会话的实际使用时长(毫秒):扣掉离开的时间。已结束的算到 endedAt,
 * 进行中且已离开的算到离开那一刻,否则算到 now。
 */
export function usedMs(s: Session, now: number): number {
  const end = s.endedAt ?? s.leftAt ?? now
  return Math.max(0, end - s.startedAt - (s.awayMs ?? 0))
}

/** 把截至 at 已经发生的时间相关转移补上 */
function settle(
  runtime: RuleRuntime,
  rule: GuardRule,
  at: number,
  ctx: FsmContext,
): { runtime: RuleRuntime; effects: FsmEffect[] } {
  let rt = runtime
  const effects: FsmEffect[] = []
  const s = rt.session

  if (s && s.status === 'active') {
    const leaveEnd = s.leftAt !== undefined ? s.leftAt + rule.graceLeaveSec * 1000 : Infinity

    if (s.mode === 'time') {
      if (s.leftAt !== undefined) {
        // 离开期间时间暂停,不会到期;只有宽限期结束会让会话结束,结束时刻是离开的那一刻
        if (leaveEnd <= at) {
          rt = withoutSession(rt)
          effects.push({ type: 'sessionEnded', session: finish(s, 'ended', s.leftAt, at, ctx) })
        }
      } else {
        const deadline = s.deadlineAt ?? Infinity
        if (deadline <= at) {
          rt = withoutSession(rt)
          if (rule.lockoutMin > 0) {
            rt = { ...rt, lockedUntil: deadline + rule.lockoutMin * MINUTE_MS }
          } else {
            rt = omit(rt, 'lockedUntil')
          }
          effects.push({ type: 'sessionEnded', session: finish(s, 'expired', deadline, at, ctx) })
          effects.push({ type: 'block', reason: 'expired' })
        }
      }
    } else if (s.leftAt !== undefined) {
      // 离开期间询问计时暂停;宽限期结束会话就结束,结束时刻是离开的那一刻
      if (leaveEnd <= at) {
        rt = withoutSession(rt)
        effects.push({ type: 'sessionEnded', session: finish(s, 'ended', s.leftAt, at, ctx) })
      }
    } else {
      const nextCheckInAt = s.nextCheckInAt ?? Infinity
      if (s.awaitingAnswerSince === undefined && at >= nextCheckInAt) {
        rt = { ...rt, session: touch({ ...s, awaitingAnswerSince: at }, at, ctx) }
        effects.push({ type: 'promptCheckIn' })
      } else if (s.awaitingAnswerSince !== undefined && at - s.awaitingAnswerSince >= CHECKIN_REPROMPT_MS) {
        rt = { ...rt, session: touch({ ...s, awaitingAnswerSince: at }, at, ctx) }
        effects.push({ type: 'promptCheckIn' })
      }
    }
  }

  if (rt.lockedUntil !== undefined && at >= rt.lockedUntil) {
    rt = omit(rt, 'lockedUntil')
  }
  return { runtime: rt, effects }
}

/** 处理一个事件,返回新的运行态和效果 */
export function step(
  runtime: RuleRuntime,
  rule: GuardRule,
  event: FsmEvent,
  ctx: FsmContext,
): FsmResult {
  const at = event.at
  const settled = settle(runtime, rule, at, ctx)
  let rt = settled.runtime
  const effects = settled.effects

  const reject = (reason: RejectReason): FsmResult => ({
    runtime: rt,
    effects: [...effects, { type: 'rejected', reason }],
  })
  const isLocked = rt.lockedUntil !== undefined && rt.lockedUntil > at

  switch (event.type) {
    case 'tick':
      return { runtime: rt, effects }

    case 'open': {
      const kept = effects.filter((e) => e.type !== 'block')
      if (isLocked) return { runtime: rt, effects: [...kept, { type: 'block', reason: 'lockout' }] }
      if (rt.session) {
        if (rt.session.leftAt !== undefined) {
          rt = { ...rt, session: resume(rt.session, at, ctx) }
        }
        return { runtime: rt, effects: [...kept, { type: 'allow' }] }
      }
      return { runtime: rt, effects: [...kept, { type: 'gate' }] }
    }

    case 'startTime': {
      if (isLocked) return reject('locked')
      if (rt.session) return reject('session_active')
      if (rule.mode === 'goal') return reject('mode_not_allowed')
      if (!rule.durationOptionsMin.includes(event.durationMin)) return reject('invalid_duration')
      const session = newSession(
        {
          id: event.sessionId,
          ruleId: rule.id,
          mode: 'time',
          startedAt: at,
          ...targetFields(event),
          deadlineAt: at + event.durationMin * MINUTE_MS,
        },
        ctx,
      )
      return { runtime: { ...rt, session }, effects: [...effects, { type: 'allow' }] }
    }

    case 'startGoal': {
      if (isLocked) return reject('locked')
      if (rt.session) return reject('session_active')
      if (rule.mode === 'time') return reject('mode_not_allowed')
      if (goalLength(event.goalText) < GOAL_MIN_LENGTH) return reject('goal_too_short')
      if (!allowedCheckInOptions(rule).includes(event.intervalMin)) return reject('invalid_interval')
      const session = newSession(
        {
          id: event.sessionId,
          ruleId: rule.id,
          mode: 'goal',
          startedAt: at,
          ...targetFields(event),
          goalText: event.goalText.trim(),
          checkInIntervalMin: event.intervalMin,
          nextCheckInAt: at + event.intervalMin * MINUTE_MS,
        },
        ctx,
      )
      return { runtime: { ...rt, session }, effects: [...effects, { type: 'allow' }] }
    }

    case 'answer': {
      const s = rt.session
      if (!s || s.mode !== 'goal' || s.awaitingAnswerSince === undefined) return reject('no_prompt')
      const checkIns = [...s.checkIns, { at, answer: event.answer }]
      const base: Session = { ...omit(s, 'awaitingAnswerSince'), checkIns }

      if (event.answer === 'done' || event.answer === 'giveUp') {
        const ended = finish(base, 'ended', at, at, ctx)
        return {
          runtime: withoutSession(rt),
          effects: [...effects, { type: 'sessionEnded', session: ended }],
        }
      }

      let streak = 0
      for (let i = checkIns.length - 1; i >= 0 && checkIns[i].answer === 'notYet'; i--) streak++
      let interval = s.checkInIntervalMin ?? rule.checkInIntervalMin
      const out: FsmEffect[] = [...effects]
      if (streak >= rule.maxNotDoneCount) {
        out.push({ type: 'suggestLeave' })
        interval = Math.max(ESCALATE_MIN_INTERVAL_MIN, Math.floor(interval / 2))
      }
      const next = touch(
        { ...base, checkInIntervalMin: interval, nextCheckInAt: at + interval * MINUTE_MS },
        at,
        ctx,
      )
      return { runtime: { ...rt, session: next }, effects: out }
    }

    case 'finish': {
      const s = rt.session
      if (!s || s.mode !== 'goal') return reject('no_goal_session')
      return {
        runtime: withoutSession(rt),
        effects: [...effects, { type: 'sessionEnded', session: finish(s, 'ended', at, at, ctx) }],
      }
    }

    case 'leave': {
      const s = rt.session
      if (s && s.status === 'active' && s.leftAt === undefined) {
        rt = { ...rt, session: touch({ ...s, leftAt: at }, at, ctx) }
      }
      return { runtime: rt, effects }
    }

    case 'return': {
      const s = rt.session
      if (s && s.leftAt !== undefined) {
        rt = { ...rt, session: resume(s, at, ctx) }
      }
      return { runtime: rt, effects }
    }

    case 'emergencyUnlock': {
      const limit = EMERGENCY_LIMIT_PER_DAY[rule.strictness]
      if (limit === 0) return reject('emergency_not_allowed')
      if (rt.lockedUntil === undefined) return reject('not_locked')
      const today = localDayKey(at, ctx.tzOffsetMin)
      const used = rt.emergencyDay === today ? (rt.emergencyUsed ?? 0) : 0
      if (used >= limit) return reject('emergency_limit')
      const session = newSession(
        {
          id: event.sessionId,
          ruleId: rule.id,
          mode: 'time',
          startedAt: at,
          ...targetFields(event),
          deadlineAt: at + EMERGENCY_UNLOCK_MIN * MINUTE_MS,
          emergency: true,
        },
        ctx,
      )
      rt = { ...omit(rt, 'lockedUntil'), session, emergencyDay: today, emergencyUsed: used + 1 }
      return { runtime: rt, effects: [...effects, { type: 'allow' }] }
    }
  }
}

/** 下一次需要唤醒的时间戳,没有则返回 null */
export function nextWakeAt(runtime: RuleRuntime, rule: GuardRule): number | null {
  const candidates: number[] = []
  const s = runtime.session
  if (s && s.status === 'active') {
    if (s.mode === 'time') {
      // 离开期间时间暂停,不会到期
      if (s.deadlineAt !== undefined && s.leftAt === undefined) candidates.push(s.deadlineAt)
    } else if (s.leftAt === undefined) {
      // 离开期间询问计时暂停
      if (s.awaitingAnswerSince !== undefined) candidates.push(s.awaitingAnswerSince + CHECKIN_REPROMPT_MS)
      else if (s.nextCheckInAt !== undefined) candidates.push(s.nextCheckInAt)
    }
    if (s.leftAt !== undefined) candidates.push(s.leftAt + rule.graceLeaveSec * 1000)
  }
  if (runtime.lockedUntil !== undefined) candidates.push(runtime.lockedUntil)
  return candidates.length === 0 ? null : Math.min(...candidates)
}

/** 运行态在 at 时刻对应的界面状态,供界面展示 */
export type RuntimePhase = 'idle' | 'timeSession' | 'goalSession' | 'checkIn' | 'blocked'

export function phaseOf(runtime: RuleRuntime, at: number): RuntimePhase {
  if (runtime.lockedUntil !== undefined && runtime.lockedUntil > at) return 'blocked'
  const s = runtime.session
  if (!s || s.status !== 'active') return 'idle'
  if (s.mode === 'time') return 'timeSession'
  return s.awaitingAnswerSince !== undefined ? 'checkIn' : 'goalSession'
}
