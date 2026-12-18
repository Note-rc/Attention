import { FsmEffect, FsmEvent, GuardRule, RuleRuntime, Session } from '../core/Types'
import { phaseOf, usedMs } from '../core/Fsm'
import { formatClockSec, formatDuration } from './LogFormat'

// 把状态机的事件 / 效果 / 会话写成一行可读文字,供日志使用(纯逻辑)。
// 不输出目标文字与应用 token:排查"为什么这时弹了拦截 / 会话为什么结束"只需要时间线与状态。

/**
 * 取 ID 的前 6 位作为日志里的短标识
 * id: 完整 ID
 */
export function shortId(id: string): string {
  return id.length <= 6 ? id : id.substring(0, 6)
}

/**
 * 规则在日志里的标签:名称(短 ID)。规则找不到时只有短 ID
 * rule: 规则,可为空
 * ruleId: 规则 ID
 */
export function ruleLabel(rule: GuardRule | undefined, ruleId: string): string {
  if (rule === undefined) return `?(${shortId(ruleId)})`
  return `${rule.name}(${shortId(ruleId)})`
}

/**
 * 描述一个状态机事件,如 answer(done)@14:05:09
 * event: 状态机事件
 * tzOffsetMin: 设备时区偏移分钟数
 */
export function describeEvent(event: FsmEvent, tzOffsetMin: number): string {
  let detail = ''
  if (event.type === 'startGoal') {
    detail = `(interval=${event.intervalMin === undefined ? '-' : event.intervalMin}m,goalLen=${event.goalText === undefined ? 0 : event.goalText.length})`
  } else if (event.type === 'answer') {
    detail = `(${event.answer === undefined ? '?' : event.answer})`
  } else if (event.type === 'finish') {
    detail = `(${event.finishAnswer === undefined ? '?' : event.finishAnswer})`
  }
  return `${event.type}${detail}@${formatClockSec(event.at, tzOffsetMin)}`
}

/**
 * 描述一个状态机效果,如 sessionEnded / rejected(goal_too_short)
 * effect: 状态机效果
 */
export function describeEffect(effect: FsmEffect): string {
  if (effect.type === 'rejected') return `rejected(${effect.reason === undefined ? '?' : effect.reason})`
  return effect.type
}

/**
 * 描述一组效果,空时返回 "-"
 * effects: 状态机效果
 */
export function describeEffects(effects: FsmEffect[]): string {
  if (effects.length === 0) return '-'
  return effects.map((effect: FsmEffect): string => describeEffect(effect)).join(',')
}

function signedDelta(ms: number): string {
  return (ms >= 0 ? '+' : '') + formatDuration(ms)
}

/**
 * 描述一个会话的状态,没有会话返回 "none"
 * session: 会话,可为空
 * now: 当前时间戳
 * tzOffsetMin: 设备时区偏移分钟数
 */
export function describeSession(session: Session | undefined, now: number, tzOffsetMin: number): string {
  if (session === undefined) return 'none'
  const parts: string[] = [
    `sid=${shortId(session.id)}`,
    `status=${session.status}`,
    `started=${formatClockSec(session.startedAt, tzOffsetMin)}`,
  ]
  if (session.endedAt !== undefined) parts.push(`ended=${formatClockSec(session.endedAt, tzOffsetMin)}`)
  parts.push(`used=${formatDuration(usedMs(session, now))}`)
  if (session.status === 'active') {
    parts.push(`next=${formatClockSec(session.nextCheckInAt, tzOffsetMin)}(${signedDelta(session.nextCheckInAt - now)})`)
    parts.push(`awaiting=${formatClockSec(session.awaitingAnswerSince, tzOffsetMin)}`)
    parts.push(`left=${formatClockSec(session.leftAt, tzOffsetMin)}`)
  }
  parts.push(`interval=${session.checkInIntervalMin}m`)
  parts.push(`checkIns=${session.checkIns.length}`)
  return parts.join(' ')
}

/**
 * 描述一条规则当前所处阶段,如 idle / goalSession / checkIn
 * runtime: 规则运行态,可为空
 */
export function describePhase(runtime: RuleRuntime | undefined): string {
  if (runtime === undefined) return 'idle'
  return phaseOf(runtime)
}

/**
 * 会话由哪个事件结束,用作 "session END reason=…"
 * answer(done / giveUp) → answer_done / answer_giveUp;finish → finish_done / finish_giveUp;
 * 其余(离开宽限到期等)→ settle_<事件类型>
 * event: 触发结算的事件
 */
export function endReasonOf(event: FsmEvent): string {
  if (event.type === 'answer') return 'answer_' + (event.answer === undefined ? '?' : event.answer)
  if (event.type === 'finish') return 'finish_' + (event.finishAnswer === undefined ? '?' : event.finishAnswer)
  return 'settle_' + event.type
}
