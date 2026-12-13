import { GOAL_MIN_LENGTH, MINUTE_MS, emergencyLimitPerDay } from './Constants'
import { allowedCheckInOptions, isActiveRule, localDayKey, phaseOf, usedMs } from './Fsm'
import { AppState, FsmEffect, GuardRule, RuleMode, RuntimePhase, SessionMode, SessionStatus, Strictness } from './Types'
import { harmonyTokensOf } from '../guard/GuardPlan'
import { sessionStrategyNames } from '../guard/GuardInbox'

// 界面路由与页面所需信息(纯逻辑):把状态机的效果、系统拦截页 want 与通知点击带来的提示,
// 变成"该打开哪个页面",并算出 Gate / 拦截页要展示的数据。与 Android Engine.gateOpen / blockedInfo 对应。

/**
 * gate: 守门页(选时长 / 写目标);blocked: 冷静期拦截页;checkIn: 目标进度询问页;
 * allow: 规则已放行(会话进行中),不需要界面,应用直接退回;none: 没有可展示的页面
 */
export type PageKind = 'gate' | 'blocked' | 'checkIn' | 'allow' | 'none'

/**
 * kind: 页面种类
 * ruleId: 页面对应的规则 ID,none 时为空串
 */
export interface RouteTarget {
  kind: PageKind
  ruleId: string
}

/**
 * ruleName: 规则名称
 * appCount: 规则已选的应用数
 * mode: 规则模式(time / goal / ask)
 * durationOptionsMin: 时长档位(分钟)
 * defaultDurationMin: 默认时长
 * checkInOptionsMin: 询问间隔档位(分钟)
 * defaultCheckInMin: 默认询问间隔
 * goalMinLength: 目标文字最少字数
 * todayCount: 今天已打开的次数
 * todayMinutes: 今天已使用的分钟数
 */
export interface GateInfo {
  ruleName: string
  appCount: number
  mode: RuleMode
  durationOptionsMin: number[]
  defaultDurationMin: number
  checkInOptionsMin: number[]
  defaultCheckInMin: number
  goalMinLength: number
  todayCount: number
  todayMinutes: number
}

/**
 * mode: 上一次会话的模式
 * goalText: 目标会话的目标文字
 * status: 结束状态
 * startedAt: 开始时间
 * endedAt: 结束时间,进行中为空
 */
export interface LastSession {
  mode: SessionMode
  goalText?: string
  status: SessionStatus
  startedAt: number
  endedAt?: number
}

/**
 * ruleName: 规则名称
 * lockedUntil: 冷静期结束时间戳;不在冷静期为空
 * strictness: 规则严格度,决定能否紧急解锁
 * emergencyLeft: 今天还剩的紧急解锁次数
 * last: 该规则最近一次会话
 */
export interface BlockedInfo {
  ruleName: string
  lockedUntil?: number
  strictness: Strictness
  emergencyLeft: number
  last?: LastSession
}

/**
 * 通知点击的提示:blocked 时间到了 / checkIn 确认进度;strategy 为触发通知的策略名,可能为空串
 */
export interface NoticeRouteHint {
  action: string
  strategy: string
}

function findActiveRule(state: AppState, ruleId: string): GuardRule | undefined {
  for (const rule of state.rules) {
    if (rule.id === ruleId && isActiveRule(rule)) return rule
  }
  return undefined
}

function phaseOfRule(state: AppState, ruleId: string, now: number): RuntimePhase {
  const runtime = state.runtime[ruleId]
  if (runtime === undefined) return 'idle'
  return phaseOf(runtime, now)
}

function lastEffect(effects: FsmEffect[]): FsmEffect | undefined {
  return effects.length === 0 ? undefined : effects[effects.length - 1]
}

/**
 * 对规则送入 open 事件后,该打开哪个页面(与 Android gateOpen 一致,另外目标询问中直接去询问页):
 * - 目标会话正在等待回答 → checkIn
 * - 最后一个效果是 block(冷静期)→ blocked
 * - 最后一个效果是 allow(会话进行中)→ allow
 * - 其他(没有会话)→ gate
 * state: open 之后的应用状态
 * ruleId: 规则 ID
 * effects: open 事件产生的效果
 * now: 当前时间戳
 */
export function routeAfterOpen(state: AppState, ruleId: string, effects: FsmEffect[], now: number): RouteTarget {
  if (findActiveRule(state, ruleId) === undefined) return { kind: 'none', ruleId: '' }
  if (phaseOfRule(state, ruleId, now) === 'checkIn') return { kind: 'checkIn', ruleId: ruleId }
  const last = lastEffect(effects)
  if (last !== undefined && last.type === 'block') return { kind: 'blocked', ruleId: ruleId }
  if (last !== undefined && last.type === 'allow') return { kind: 'allow', ruleId: ruleId }
  return { kind: 'gate', ruleId: ruleId }
}

/**
 * 通知点击后该打开哪个页面。通知由扩展在策略生效时发出,到点时会话可能已被主进程结算,
 * 所以先按策略名在进行中的会话与历史会话里找到规则,再按规则当前的状态决定:
 * - checkIn 且规则正等待回答 → checkIn
 * - blocked 且规则仍在冷静期 → blocked
 * - 其余(冷静期已过、会话已结束)→ none,回到规则列表
 * state: 应用状态
 * hint: 通知带来的提示
 * now: 当前时间戳
 */
export function routeFromNotice(state: AppState, hint: NoticeRouteHint, now: number): RouteTarget {
  const ruleId = ruleOfStrategy(state, hint.strategy)
  if (ruleId === undefined || findActiveRule(state, ruleId) === undefined) return { kind: 'none', ruleId: '' }
  const phase = phaseOfRule(state, ruleId, now)
  if (hint.action === 'checkIn' && phase === 'checkIn') return { kind: 'checkIn', ruleId: ruleId }
  if (hint.action === 'blocked' && phase === 'blocked') return { kind: 'blocked', ruleId: ruleId }
  return { kind: 'none', ruleId: '' }
}

/**
 * 由策略名找到它所属的规则 ID:先找进行中的会话,再找历史会话(最近的优先);找不到返回 undefined
 * state: 应用状态
 * strategy: 守护策略名(fg_t_ / fg_u_ / fg_g_ + 会话 ID)
 */
export function ruleOfStrategy(state: AppState, strategy: string): string | undefined {
  if (strategy.length === 0) return undefined
  for (const rule of state.rules) {
    const session = state.runtime[rule.id]?.session
    if (session !== undefined && sessionStrategyNames(session).indexOf(strategy) >= 0) return rule.id
  }
  for (let i = state.sessions.length - 1; i >= 0; i--) {
    const session = state.sessions[i]
    if (sessionStrategyNames(session).indexOf(strategy) >= 0) return session.ruleId
  }
  return undefined
}

/**
 * Gate 页展示的数据;规则不存在或已停用返回 undefined
 * state: 应用状态
 * ruleId: 规则 ID
 * now: 当前时间戳
 * tzOffsetMin: 设备时区偏移分钟数,用于划分"今天"
 */
export function gateInfoOf(state: AppState, ruleId: string, now: number, tzOffsetMin: number): GateInfo | undefined {
  const rule = findActiveRule(state, ruleId)
  if (rule === undefined) return undefined
  const today = localDayKey(now, tzOffsetMin)
  let count = 0
  let ms = 0
  for (const s of state.sessions) {
    if (s.ruleId !== ruleId || localDayKey(s.startedAt, tzOffsetMin) !== today) continue
    count++
    ms += usedMs(s, now)
  }
  // 进行中的会话还没有归档,也算今天已使用
  const active = state.runtime[ruleId]?.session
  if (active !== undefined && localDayKey(active.startedAt, tzOffsetMin) === today) {
    count++
    ms += usedMs(active, now)
  }
  return {
    ruleName: rule.name,
    appCount: harmonyTokensOf(rule).length,
    mode: rule.mode,
    durationOptionsMin: rule.durationOptionsMin.slice(),
    defaultDurationMin: rule.defaultDurationMin,
    checkInOptionsMin: allowedCheckInOptions(rule),
    defaultCheckInMin: rule.checkInIntervalMin,
    goalMinLength: GOAL_MIN_LENGTH,
    todayCount: count,
    todayMinutes: Math.round(ms / MINUTE_MS),
  }
}

/**
 * 拦截页展示的数据;规则不存在或已删除返回 undefined
 * state: 应用状态
 * ruleId: 规则 ID
 * now: 当前时间戳
 * tzOffsetMin: 设备时区偏移分钟数,用于划分"今天"的紧急解锁次数
 */
export function blockedInfoOf(state: AppState, ruleId: string, now: number, tzOffsetMin: number): BlockedInfo | undefined {
  let rule: GuardRule | undefined = undefined
  for (const r of state.rules) {
    if (r.id === ruleId && !r.deleted) rule = r
  }
  if (rule === undefined) return undefined
  const runtime = state.runtime[ruleId]
  const lockedUntil = runtime?.lockedUntil !== undefined && runtime.lockedUntil > now ? runtime.lockedUntil : undefined
  const today = localDayKey(now, tzOffsetMin)
  const used = runtime?.emergencyDay === today ? (runtime.emergencyUsed ?? 0) : 0
  const info: BlockedInfo = {
    ruleName: rule.name,
    strictness: rule.strictness,
    emergencyLeft: Math.max(0, emergencyLimitPerDay(rule.strictness) - used),
  }
  if (lockedUntil !== undefined) info.lockedUntil = lockedUntil

  let lastAt = -1
  for (const s of state.sessions) {
    if (s.ruleId !== ruleId) continue
    const at = s.endedAt ?? s.startedAt
    if (at > lastAt) {
      lastAt = at
      const last: LastSession = { mode: s.mode, status: s.status, startedAt: s.startedAt }
      if (s.goalText !== undefined) last.goalText = s.goalText
      if (s.endedAt !== undefined) last.endedAt = s.endedAt
      info.last = last
    }
  }
  return info
}
