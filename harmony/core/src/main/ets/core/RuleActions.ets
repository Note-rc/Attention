import { AppState } from './Types'

/** 停止并暂停规则:归档会话,随后由 Enforcer 撤销该规则的限制。 */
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
 * 距离下一次询问的秒数,界面展示倒计时用。没有进行中的会话、已在等待回答,或会话处于离开状态(计时暂停)时返回 0。
 * state: 应用状态
 * ruleId: 规则 ID
 * now: 当前时间戳
 */
export function secondsToNextCheckIn(state: AppState, ruleId: string, now: number): number {
  const session = state.runtime[ruleId]?.session
  if (session === undefined || session.status !== 'active') return 0
  if (session.awaitingAnswerSince !== undefined || session.leftAt !== undefined) return 0
  return Math.max(0, Math.ceil((session.nextCheckInAt - now) / 1000))
}
