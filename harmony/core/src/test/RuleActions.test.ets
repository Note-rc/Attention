import { describe, it, expect } from '@ohos/hypium'
import {
  AppState, createDefaultRule, createDefaultSettings, step,
  stopRule, deleteRule, secondsToNextCheckIn, planGuard,
} from '../../Index'

function stateWithSession(): AppState {
  const rule = createDefaultRule('r1', 'phone', 0)
  rule.targets = [{ kind: 'harmony', value: 'test-token', addedAt: 0 }]
  const runtime = step({ ruleId: 'r1' }, rule, {
    type: 'startGoal', at: 1000, sessionId: 'session', goalText: '写完周报初稿', intervalMin: 5,
  }, { deviceId: 'phone', tzOffsetMin: 0 }).runtime
  return {
    rules: [rule], runtime: { 'r1': runtime }, sessions: [],
    settings: createDefaultSettings('phone', 0), deviceId: 'phone',
  }
}

export default function ruleActionsTest(): void {
  describe('下次询问倒计时与规则操作', () => {
    it('倒计时由下次询问时刻计算,后台经过的时间仍扣除且到点不显示负数', 0, () => {
      const state = stateWithSession()
      expect(secondsToNextCheckIn(state, 'r1', 1000)).assertEqual(300)
      expect(secondsToNextCheckIn(state, 'r1', 62000)).assertEqual(239)
      expect(secondsToNextCheckIn(state, 'r1', 301001)).assertEqual(0)
      expect(state.runtime['r1'].session?.nextCheckInAt).assertEqual(301000)
    })
    it('没有会话、等待回答或离开中时倒计时为 0', 0, () => {
      const state = stateWithSession()
      expect(secondsToNextCheckIn(state, 'nope', 1000)).assertEqual(0)
      const session = state.runtime['r1'].session
      if (session === undefined) throw new Error('no session')
      session.leftAt = 2000
      expect(secondsToNextCheckIn(state, 'r1', 3000)).assertEqual(0)
      session.leftAt = undefined
      session.awaitingAnswerSince = 301000
      expect(secondsToNextCheckIn(state, 'r1', 302000)).assertEqual(0)
    })
    it('停止归档一次会话、撤销策略并解除规则限制', 0, () => {
      const state = stateWithSession()
      stopRule(state, 'r1', 10000)
      stopRule(state, 'r1', 11000)
      expect(state.sessions.length).assertEqual(1)
      expect(state.sessions[0].endedAt).assertEqual(10000)
      expect(state.sessions[0].status).assertEqual('ended')
      expect(state.runtime['r1'].session === undefined).assertTrue()
      expect(state.rules[0].enabled).assertFalse()
      const plan = planGuard(state, 11000, 0)
      expect(plan.blockedTokens.length).assertEqual(0)
      expect(plan.strategies.length).assertEqual(0)
    })
    it('删除进行中的规则保留墓碑和目标,不再参与系统限制', 0, () => {
      const state = stateWithSession()
      deleteRule(state, 'r1', 10000)
      expect(state.rules[0].deleted).assertTrue()
      expect(state.rules[0].targets[0].value).assertEqual('test-token')
      expect(state.sessions.length).assertEqual(1)
      expect(planGuard(state, 11000, 0).strategies.length).assertEqual(0)
      expect(planGuard(state, 11000, 0).blockedTokens.length).assertEqual(0)
    })
    it('停止后重新启用,可以直接开始新的目标', 0, () => {
      const state = stateWithSession()
      stopRule(state, 'r1', 302000)
      state.rules[0].enabled = true
      const result = step(state.runtime['r1'], state.rules[0], {
        type: 'startGoal', at: 303000, sessionId: 'new-session', goalText: '整理本周待办', intervalMin: 5,
      }, { deviceId: 'phone', tzOffsetMin: 0 })
      expect(result.runtime.session?.id).assertEqual('new-session')
    })
  })
}
