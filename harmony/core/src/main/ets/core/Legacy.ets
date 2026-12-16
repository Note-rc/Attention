import { cloneSession } from './Fsm'
import { copyRule } from './RuleDraft'
import { AppState, GuardRule, RuleRuntime, Session } from './Types'

// 旧版本留下的数据:限定时长功能已经移除,这类会话读取时直接丢弃,不做迁移。
// 规则里多出来的旧字段(模式、时长档位、锁定、绕过强度等)通过重建规则对象清掉,
// 旧运行态里的锁定和紧急解锁计数也不再保留,旧规则读出来就是普通的目标规则。

/**
 * 是否是旧版本的会话:限定时长会话、超时被拦截的会话,
 * 以及缺少目标文本或询问时间的会话(新版本的会话都必须有目标)。
 * 入参来自磁盘上的 JSON,类型声明之外的字段可能缺失,所以按运行时类型判断。
 * s: 读入的会话
 */
export function isLegacySession(s: Session): boolean {
  if (typeof s.goalText !== 'string') return true
  if (typeof s.checkInIntervalMin !== 'number' || typeof s.nextCheckInAt !== 'number') return true
  const status: string = s.status
  return status === 'expired'
}

/**
 * 清理读入的状态(原地修改):规则只保留现行字段,历史里的旧会话和运行态里的旧会话、锁定、紧急解锁计数一并丢弃。
 * state: 从磁盘读入的状态
 */
export function dropLegacyData(state: AppState): void {
  const rules: GuardRule[] = []
  for (const rule of state.rules) {
    rules.push(copyRule(rule))
  }
  state.rules = rules

  const sessions: Session[] = []
  for (const s of state.sessions) {
    if (!isLegacySession(s)) sessions.push(cloneSession(s))
  }
  state.sessions = sessions

  const runtime: Record<string, RuleRuntime> = {}
  for (const rule of state.rules) {
    const session = state.runtime[rule.id]?.session
    if (session !== undefined && !isLegacySession(session)) {
      runtime[rule.id] = { ruleId: rule.id, session: cloneSession(session) }
    }
  }
  state.runtime = runtime
}
