import { AppState, FsmEvent, GuardRule } from '../core/Types'
import { isActiveRule } from '../core/Fsm'
import { harmonyTokensOf } from './GuardPlan'
import { sessionStrategyNames } from './GuardInbox'

// 系统拦截页跳回本应用时携带的 want 参数解析(纯逻辑)。参数含义见 docs/platform/harmony.md。

/**
 * token: 被管控应用的 token;缺省表示无法确定是哪个应用
 * strategyNames: 当前生效(已触发)的守护策略名列表
 */
export interface GuardWantParams {
  token?: string
  strategyNames: string[]
}

/**
 * ruleId: 命中的规则 ID,未命中为 undefined
 * matchedStrategy: 命中的本应用会话策略名,未命中为 undefined
 * events: 应依次送入状态机的事件
 */
export interface GuardWantResolution {
  ruleId?: string
  matchedStrategy?: string
  events: FsmEvent[]
}

function findRuleByToken(state: AppState, token: string): GuardRule | undefined {
  for (const rule of state.rules) {
    if (!isActiveRule(rule)) continue
    if (harmonyTokensOf(rule).indexOf(token) >= 0) return rule
  }
  return undefined
}

/**
 * 解析从系统拦截页进入本应用的 want,得到要送入状态机的事件:
 * 1. 若 strategyNames 含该规则进行中会话的策略名,说明系统已触发(时长用尽或到了打断时刻),先送 usageDue。
 *    系统不会在后台唤醒本应用,可能是几小时后才进来,由状态机以 min(at, deadlineAt) 作为结束时刻结算。
 * 2. 再送 open,由状态机决定守门、放行或拦截(锁定期内)。
 * state: 当前应用状态
 * params: want 参数
 * at: 收到 want 的时间戳
 */
export function resolveGuardWant(state: AppState, params: GuardWantParams, at: number): GuardWantResolution {
  const events: FsmEvent[] = []
  if (params.token === undefined || params.token.length === 0) {
    return { events }
  }
  const rule = findRuleByToken(state, params.token)
  if (rule === undefined) {
    return { events }
  }

  let matched: string | undefined = undefined
  const session = state.runtime[rule.id]?.session
  if (session !== undefined && session.status === 'active') {
    for (const name of sessionStrategyNames(session)) {
      if (params.strategyNames.indexOf(name) >= 0) {
        matched = name
        break
      }
    }
    if (matched !== undefined) events.push({ type: 'usageDue', at })
  }
  events.push({ type: 'open', at })
  return { ruleId: rule.id, matchedStrategy: matched, events }
}
