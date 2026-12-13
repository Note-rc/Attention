import { AppState } from './Types'

/** 停止并暂停规则:归档会话,清除锁定期,随后由 Enforcer 撤销该规则的限制。 */
export function stopRule(state: AppState, ruleId: string, at: number): void {
  const rule = state.rules.find((item) => item.id === ruleId && !item.deleted)
  if (rule === undefined) return
  const runtime = state.runtime[ruleId]
  const session = runtime?.session
  if (session !== undefined && session.status === 'active') {
    session.status = 'ended'
    session.endedAt = at
    session.updatedAt = at
    session.deviceId = state.deviceId
    state.sessions.push(session)
  }
  state.runtime[ruleId] = { ruleId }
  rule.enabled = false
  rule.updatedAt = at
  rule.deviceId = state.deviceId
}

/** 保留删除墓碑及目标,同步系统限制时仍能解除这些目标的直接限制。 */
export function deleteRule(state: AppState, ruleId: string, at: number): void {
  stopRule(state, ruleId, at)
  const rule = state.rules.find((item) => item.id === ruleId)
  if (rule === undefined) return
  rule.deleted = true
  rule.updatedAt = at
  rule.deviceId = state.deviceId
}

/**
 * 按使用量计时的进行中会话的额度(分钟);不是按使用量计时(或没有进行中的会话)返回 undefined。
 * 系统不提供剩余用量(queryGuardStrategyData 需要 26.0.0 SDK),界面只能展示额度。
 */
export function usageQuotaOf(state: AppState, ruleId: string): number | undefined {
  const session = state.runtime[ruleId]?.session
  if (session === undefined || session.status !== 'active') return undefined
  return session.usageQuotaMin
}

/**
 * 墙钟倒计时:只读取持久化截止时间,切后台/重启后不会重新开始。
 * 按使用量计时的会话没有墙钟倒计时(deadlineAt 只是兜底时限),返回 0,界面应改用 usageQuotaOf。
 */
export function remainingSeconds(state: AppState, ruleId: string, now: number): number {
  const runtime = state.runtime[ruleId]
  const session = runtime?.session
  if (session !== undefined && session.usageQuotaMin !== undefined) return 0
  const deadline = session?.deadlineAt ?? runtime?.lockedUntil
  if (deadline === undefined) return 0
  return Math.max(0, Math.ceil((deadline - now) / 1000))
}
