import { describe, it, expect } from '@ohos/hypium'
import {
  AppState,
  FsmContext,
  FsmEffect,
  GuardRule,
  RuleRuntime,
  createDefaultRule,
  createDefaultSettings,
  gateInfoOf,
  goalStrategyName,
  routeAfterOpen,
  routeFromNotice,
  ruleOfStrategy,
  step,
} from '../../Index'

// 界面路由与 Gate 信息

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const MIN = 60000
// 2026-12-07 12:00 UTC
const NOW = Date.UTC(2026, 11, 7, 12, 0, 0)

function makeRule(id: string): GuardRule {
  const rule = createDefaultRule(id, 'dev-test', 0, `规则${id}`)
  rule.targets = [{ kind: 'harmony', value: `tok-${id}`, addedAt: 0 }]
  return rule
}

function makeState(rules: GuardRule[], runtimes: RuleRuntime[]): AppState {
  const runtime: Record<string, RuleRuntime> = {}
  for (const rt of runtimes) runtime[rt.ruleId] = rt
  return { rules, runtime, sessions: [], settings: createDefaultSettings('dev-test', 0), deviceId: 'dev-test' }
}

function startGoal(rule: GuardRule, at: number, sessionId: string, intervalMin: number): RuleRuntime {
  return step(
    { ruleId: rule.id }, rule,
    { type: 'startGoal', at, sessionId, goalText: '写完周报初稿', intervalMin },
    CTX,
  ).runtime
}

function openEffects(state: AppState, rule: GuardRule, at: number): FsmEffect[] {
  const result = step(state.runtime[rule.id] ?? { ruleId: rule.id }, rule, { type: 'open', at }, CTX)
  state.runtime[rule.id] = result.runtime
  return result.effects
}

export default function routeTest(): void {
  describe('routeAfterOpen', () => {
    it('没有会话 → gate', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [])
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW))
      expect(route.kind).assertEqual('gate')
      expect(route.ruleId).assertEqual('r1')
    })

    it('目标会话进行中 → allow', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [startGoal(rule, NOW, 's1', 15)])
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW + MIN))
      expect(route.kind).assertEqual('allow')
    })

    it('目标会话正在等待回答 → checkIn', 0, () => {
      const rule = makeRule('r1')
      const waiting = step(startGoal(rule, NOW, 's1', 10), rule, { type: 'tick', at: NOW + 10 * MIN }, CTX).runtime
      const state = makeState([rule], [waiting])
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW + 10 * MIN))
      expect(route.kind).assertEqual('checkIn')
    })

    it('规则不存在、已停用或已删除 → none', 0, () => {
      const rule = makeRule('r1')
      rule.enabled = false
      const state = makeState([rule], [])
      expect(routeAfterOpen(state, 'r1', []).kind).assertEqual('none')
      expect(routeAfterOpen(state, 'missing', []).kind).assertEqual('none')
      expect(routeAfterOpen(state, 'r1', []).ruleId).assertEqual('')
    })
  })

  describe('通知点击路由', () => {
    it('ruleOfStrategy:进行中会话与历史会话都能按策略名找到规则', 0, () => {
      const rule = makeRule('r1')
      const started = startGoal(rule, NOW, 'ab12-cd34', 10)
      const state = makeState([rule], [started])
      expect(ruleOfStrategy(state, goalStrategyName('ab12-cd34'))).assertEqual('r1')
      expect(ruleOfStrategy(state, 'fg_g_unknown') === undefined).assertTrue()
      expect(ruleOfStrategy(state, 'fg_t_ab12cd34') === undefined).assertTrue()
      expect(ruleOfStrategy(state, '') === undefined).assertTrue()

      const ended = step(started, rule, { type: 'finish', at: NOW + 16 * MIN, answer: 'done' }, CTX)
      state.runtime['r1'] = ended.runtime
      for (const effect of ended.effects) {
        if (effect.type === 'sessionEnded' && effect.session !== undefined) state.sessions.push(effect.session)
      }
      expect(state.runtime['r1'].session === undefined).assertTrue()
      expect(ruleOfStrategy(state, goalStrategyName('ab12-cd34'))).assertEqual('r1')
    })

    it('checkIn 通知:规则正等待回答 → checkIn;已回答 → none', 0, () => {
      const rule = makeRule('r1')
      const waiting = step(startGoal(rule, NOW, 'g1', 10), rule, { type: 'tick', at: NOW + 10 * MIN }, CTX).runtime
      const state = makeState([rule], [waiting])
      const hint = { action: 'checkIn', strategy: goalStrategyName('g1') }
      expect(routeFromNotice(state, hint).kind).assertEqual('checkIn')
      expect(routeFromNotice(state, hint).ruleId).assertEqual('r1')
      const answered = step(waiting, rule, { type: 'answer', at: NOW + 11 * MIN, answer: 'notYet' }, CTX).runtime
      state.runtime['r1'] = answered
      expect(routeFromNotice(state, hint).kind).assertEqual('none')
    })

    it('动作不符、策略名未知 → none', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [])
      expect(routeFromNotice(state, { action: 'checkIn', strategy: '' }).kind).assertEqual('none')
      expect(routeFromNotice(state, { action: 'other', strategy: 'fg_g_x' }).kind).assertEqual('none')
    })
  })

  describe('gateInfoOf', () => {
    it('Gate 信息:询问间隔档位、今天的次数与分钟(按时区划分今天)', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [])
      state.sessions.push({
        id: 's1', ruleId: 'r1', startedAt: NOW - 3 * 3600000, endedAt: NOW - 3 * 3600000 + 20 * MIN,
        goalText: '写完周报初稿', checkInIntervalMin: 10, nextCheckInAt: NOW - 3 * 3600000 + 10 * MIN,
        checkIns: [], status: 'ended', deviceId: 'dev-test', schemaVersion: 1, updatedAt: 0, deleted: false,
      })
      state.sessions.push({
        id: 's2', ruleId: 'r1', startedAt: NOW - 30 * 3600000, endedAt: NOW - 30 * 3600000 + 20 * MIN,
        goalText: '写完周报初稿', checkInIntervalMin: 10, nextCheckInAt: NOW - 30 * 3600000 + 10 * MIN,
        checkIns: [], status: 'ended', deviceId: 'dev-test', schemaVersion: 1, updatedAt: 0, deleted: false,
      })
      const info = gateInfoOf(state, 'r1', NOW, 0)
      expect(info !== undefined).assertTrue()
      expect(info?.ruleName).assertEqual('规则r1')
      expect(info?.appCount).assertEqual(1)
      expect(info?.checkInOptionsMin.join(',')).assertEqual('5,10,15')
      expect(info?.defaultCheckInMin).assertEqual(15)
      expect(info?.goalMinLength).assertEqual(2)
      expect(info?.todayCount).assertEqual(1)
      expect(info?.todayMinutes).assertEqual(20)
      expect(gateInfoOf(state, 'missing', NOW, 0) === undefined).assertTrue()
    })
  })
}
