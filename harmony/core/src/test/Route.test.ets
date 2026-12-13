import { describe, it, expect } from '@ohos/hypium'
import {
  AppState,
  FsmContext,
  FsmEffect,
  GuardRule,
  RuleRuntime,
  blockedInfoOf,
  createDefaultRule,
  createDefaultSettings,
  gateInfoOf,
  goalStrategyName,
  routeAfterOpen,
  routeFromNotice,
  ruleOfStrategy,
  step,
  timeStrategyName,
  usageStrategyName,
} from '../../Index'

// 界面路由与 Gate / 拦截页信息

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const MIN = 60000
// 2026-12-07 12:00 UTC
const NOW = Date.UTC(2026, 11, 7, 12, 0, 0)

function makeRule(id: string, mode: 'time' | 'goal' | 'ask' = 'ask'): GuardRule {
  const rule = createDefaultRule(id, 'dev-test', 0, `规则${id}`)
  rule.mode = mode
  rule.targets = [{ kind: 'harmony', value: `tok-${id}`, addedAt: 0 }]
  return rule
}

function makeState(rules: GuardRule[], runtimes: RuleRuntime[]): AppState {
  const runtime: Record<string, RuleRuntime> = {}
  for (const rt of runtimes) runtime[rt.ruleId] = rt
  return { rules, runtime, sessions: [], settings: createDefaultSettings('dev-test', 0), deviceId: 'dev-test' }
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
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW), NOW)
      expect(route.kind).assertEqual('gate')
      expect(route.ruleId).assertEqual('r1')
    })

    it('冷静期内 → blocked', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [{ ruleId: 'r1', lockedUntil: NOW + 10 * MIN }])
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW), NOW)
      expect(route.kind).assertEqual('blocked')
    })

    it('时间会话进行中 → allow', 0, () => {
      const rule = makeRule('r1')
      const started = step({ ruleId: 'r1' }, rule, { type: 'startTime', at: NOW, sessionId: 's1', durationMin: 15 }, CTX).runtime
      const state = makeState([rule], [started])
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW + MIN), NOW + MIN)
      expect(route.kind).assertEqual('allow')
    })

    it('目标会话正在等待回答 → checkIn', 0, () => {
      const rule = makeRule('r1', 'goal')
      const started = step({ ruleId: 'r1' }, rule, { type: 'startGoal', at: NOW, sessionId: 's1', goalText: '写完周报初稿', intervalMin: 10 }, CTX).runtime
      const waiting = step(started, rule, { type: 'tick', at: NOW + 10 * MIN }, CTX).runtime
      const state = makeState([rule], [waiting])
      const route = routeAfterOpen(state, 'r1', openEffects(state, rule, NOW + 10 * MIN), NOW + 10 * MIN)
      expect(route.kind).assertEqual('checkIn')
    })

    it('规则不存在、已停用或已删除 → none', 0, () => {
      const rule = makeRule('r1')
      rule.enabled = false
      const state = makeState([rule], [])
      expect(routeAfterOpen(state, 'r1', [], NOW).kind).assertEqual('none')
      expect(routeAfterOpen(state, 'missing', [], NOW).kind).assertEqual('none')
      expect(routeAfterOpen(state, 'r1', [], NOW).ruleId).assertEqual('')
    })
  })

  describe('通知点击路由', () => {
    it('ruleOfStrategy:进行中会话与历史会话都能按策略名找到规则', 0, () => {
      const rule = makeRule('r1')
      const started = step({ ruleId: 'r1' }, rule, { type: 'startTime', at: NOW, sessionId: 'ab12-cd34', durationMin: 15 }, CTX).runtime
      const state = makeState([rule], [started])
      expect(ruleOfStrategy(state, timeStrategyName('ab12-cd34'))).assertEqual('r1')
      expect(ruleOfStrategy(state, usageStrategyName('ab12-cd34'))).assertEqual('r1')
      expect(ruleOfStrategy(state, 'fg_t_unknown') === undefined).assertTrue()
      expect(ruleOfStrategy(state, '') === undefined).assertTrue()

      const ended = step(started, rule, { type: 'usageDue', at: NOW + 16 * MIN }, CTX)
      state.runtime['r1'] = ended.runtime
      for (const effect of ended.effects) {
        if (effect.type === 'sessionEnded' && effect.session !== undefined) state.sessions.push(effect.session)
      }
      expect(state.runtime['r1'].session === undefined).assertTrue()
      expect(ruleOfStrategy(state, timeStrategyName('ab12-cd34'))).assertEqual('r1')
    })

    it('blocked 通知:会话已结算且仍在冷静期 → blocked,冷静期过了 → none', 0, () => {
      const rule = makeRule('r1')
      const started = step({ ruleId: 'r1' }, rule, { type: 'startTime', at: NOW, sessionId: 'ab12', durationMin: 15 }, CTX).runtime
      const ended = step(started, rule, { type: 'usageDue', at: NOW + 15 * MIN }, CTX)
      const state = makeState([rule], [ended.runtime])
      for (const effect of ended.effects) {
        if (effect.type === 'sessionEnded' && effect.session !== undefined) state.sessions.push(effect.session)
      }
      const hint = { action: 'blocked', strategy: timeStrategyName('ab12') }
      expect(routeFromNotice(state, hint, NOW + 16 * MIN).kind).assertEqual('blocked')
      expect(routeFromNotice(state, hint, NOW + 16 * MIN).ruleId).assertEqual('r1')
      expect(routeFromNotice(state, hint, NOW + 15 * MIN + rule.lockoutMin * MIN).kind).assertEqual('none')
    })

    it('checkIn 通知:规则正等待回答 → checkIn;已回答 → none', 0, () => {
      const rule = makeRule('r1', 'goal')
      const started = step({ ruleId: 'r1' }, rule, { type: 'startGoal', at: NOW, sessionId: 'g1', goalText: '写完周报初稿', intervalMin: 10 }, CTX).runtime
      const waiting = step(started, rule, { type: 'tick', at: NOW + 10 * MIN }, CTX).runtime
      const state = makeState([rule], [waiting])
      const hint = { action: 'checkIn', strategy: goalStrategyName('g1') }
      expect(routeFromNotice(state, hint, NOW + 10 * MIN).kind).assertEqual('checkIn')
      const answered = step(waiting, rule, { type: 'answer', at: NOW + 11 * MIN, answer: 'notYet' }, CTX).runtime
      state.runtime['r1'] = answered
      expect(routeFromNotice(state, hint, NOW + 11 * MIN).kind).assertEqual('none')
    })

    it('动作与规则状态不符、策略名未知 → none', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [])
      expect(routeFromNotice(state, { action: 'blocked', strategy: '' }, NOW).kind).assertEqual('none')
      expect(routeFromNotice(state, { action: 'other', strategy: 'fg_t_x' }, NOW).kind).assertEqual('none')
    })
  })

  describe('gateInfoOf / blockedInfoOf', () => {
    it('Gate 信息:档位、询问间隔档位、今天的次数与分钟(按时区划分今天)', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [])
      state.sessions.push({
        id: 's1', ruleId: 'r1', mode: 'time', startedAt: NOW - 3 * 3600000, endedAt: NOW - 3 * 3600000 + 20 * MIN,
        checkIns: [], status: 'ended', deviceId: 'dev-test', schemaVersion: 1, updatedAt: 0, deleted: false,
      })
      state.sessions.push({
        id: 's2', ruleId: 'r1', mode: 'time', startedAt: NOW - 30 * 3600000, endedAt: NOW - 30 * 3600000 + 20 * MIN,
        checkIns: [], status: 'ended', deviceId: 'dev-test', schemaVersion: 1, updatedAt: 0, deleted: false,
      })
      const info = gateInfoOf(state, 'r1', NOW, 0)
      expect(info !== undefined).assertTrue()
      expect(info?.ruleName).assertEqual('规则r1')
      expect(info?.appCount).assertEqual(1)
      expect(info?.durationOptionsMin.join(',')).assertEqual('5,10,15,30')
      expect(info?.defaultDurationMin).assertEqual(15)
      expect(info?.checkInOptionsMin.join(',')).assertEqual('5,10,15')
      expect(info?.defaultCheckInMin).assertEqual(15)
      expect(info?.goalMinLength).assertEqual(2)
      expect(info?.todayCount).assertEqual(1)
      expect(info?.todayMinutes).assertEqual(20)
      expect(gateInfoOf(state, 'missing', NOW, 0) === undefined).assertTrue()
    })

    it('拦截页信息:冷静期、紧急解锁剩余次数、最近一次会话', 0, () => {
      const rule = makeRule('r1')
      rule.strictness = 'relaxed'
      const state = makeState([rule], [{ ruleId: 'r1', lockedUntil: NOW + 20 * MIN, emergencyDay: '2026-12-07', emergencyUsed: 1 }])
      state.sessions.push({
        id: 's1', ruleId: 'r1', mode: 'goal', goalText: '写完周报初稿', startedAt: NOW - 40 * MIN, endedAt: NOW - 10 * MIN,
        checkIns: [], status: 'ended', deviceId: 'dev-test', schemaVersion: 1, updatedAt: 0, deleted: false,
      })
      const info = blockedInfoOf(state, 'r1', NOW, 0)
      expect(info?.ruleName).assertEqual('规则r1')
      expect(info?.lockedUntil).assertEqual(NOW + 20 * MIN)
      expect(info?.strictness).assertEqual('relaxed')
      expect(info?.emergencyLeft).assertEqual(2)
      expect(info?.last?.goalText).assertEqual('写完周报初稿')
      expect(info?.last?.endedAt).assertEqual(NOW - 10 * MIN)
    })

    it('拦截页信息:冷静期已过不再带 lockedUntil;跨天的紧急解锁次数重置;none 严格度为 0 次', 0, () => {
      const rule = makeRule('r1')
      const state = makeState([rule], [{ ruleId: 'r1', lockedUntil: NOW - MIN, emergencyDay: '2026-12-06', emergencyUsed: 1 }])
      const info = blockedInfoOf(state, 'r1', NOW, 0)
      expect(info?.lockedUntil === undefined).assertTrue()
      expect(info?.emergencyLeft).assertEqual(1)
      rule.strictness = 'none'
      expect(blockedInfoOf(state, 'r1', NOW, 0)?.emergencyLeft).assertEqual(0)
      expect(blockedInfoOf(state, 'missing', NOW, 0) === undefined).assertTrue()
    })
  })
}
