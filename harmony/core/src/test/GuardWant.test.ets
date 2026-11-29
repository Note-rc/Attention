import { describe, it, expect } from '@ohos/hypium'
import {
  AppState,
  FsmContext,
  FsmEffect,
  GuardRule,
  RuleRuntime,
  createDefaultRule,
  createDefaultSettings,
  goalStrategyName,
  phaseOf,
  resolveGuardWant,
  step,
  timeStrategyName,
} from '../../Index'

// 系统拦截页跳回本应用的 want 解析:token 找规则,命中本应用会话策略时先送 usageDue 再送 open

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const SESSION_ID = 'ab12-cd34-ef56'
const MIN = 60000

function makeRule(mode: 'time' | 'goal' | 'ask'): GuardRule {
  const rule = createDefaultRule('r1', 'dev-test', 0, '短视频')
  rule.mode = mode
  rule.lockoutMin = 30
  rule.targets = [{ kind: 'harmony', value: 'tok-a', addedAt: 0 }]
  return rule
}

function makeState(rule: GuardRule, runtime: RuleRuntime | undefined): AppState {
  const rt: Record<string, RuleRuntime> = {}
  if (runtime !== undefined) rt[rule.id] = runtime
  return { rules: [rule], runtime: rt, sessions: [], settings: createDefaultSettings('dev-test', 0), deviceId: 'dev-test' }
}

function eventTypes(types: string[]): string {
  return types.join(',')
}

export default function guardWantTest(): void {
  describe('resolveGuardWant', () => {
    it('没有 token 或 token 不属于任何规则时不产生事件', 0, () => {
      const rule = makeRule('ask')
      const state = makeState(rule, undefined)
      const noToken = resolveGuardWant(state, { strategyNames: [] }, 1000)
      expect(noToken.events.length).assertEqual(0)
      expect(noToken.ruleId === undefined).assertTrue()

      const unknown = resolveGuardWant(state, { token: 'tok-x', strategyNames: [] }, 1000)
      expect(unknown.events.length).assertEqual(0)
      expect(unknown.ruleId === undefined).assertTrue()
    })

    it('已停用的规则不匹配', 0, () => {
      const rule = makeRule('ask')
      rule.enabled = false
      const result = resolveGuardWant(makeState(rule, undefined), { token: 'tok-a', strategyNames: [] }, 1000)
      expect(result.events.length).assertEqual(0)
    })

    it('空闲时只送 open', 0, () => {
      const rule = makeRule('ask')
      const result = resolveGuardWant(makeState(rule, undefined), { token: 'tok-a', strategyNames: [] }, 1000)
      expect(result.ruleId).assertEqual('r1')
      expect(result.matchedStrategy === undefined).assertTrue()
      const types: string[] = []
      for (const e of result.events) types.push(e.type)
      expect(eventTypes(types)).assertEqual('open')
    })

    it('策略名与进行中会话不符时不当作系统已触发', 0, () => {
      const rule = makeRule('ask')
      const rt = step({ ruleId: 'r1' }, rule, { type: 'startTime', at: 0, sessionId: SESSION_ID, durationMin: 15 }, CTX).runtime
      const result = resolveGuardWant(
        makeState(rule, rt),
        { token: 'tok-a', strategyNames: ['fg_t_someoneelse'] },
        5 * MIN,
      )
      const types: string[] = []
      for (const e of result.events) types.push(e.type)
      expect(eventTypes(types)).assertEqual('open')
      expect(result.matchedStrategy === undefined).assertTrue()
    })

    it('命中时间会话策略:先 usageDue 再 open,最终落在锁定拦截', 0, () => {
      const rule = makeRule('ask')
      const rt = step({ ruleId: 'r1' }, rule, { type: 'startTime', at: 0, sessionId: SESSION_ID, durationMin: 15 }, CTX).runtime
      const result = resolveGuardWant(
        makeState(rule, rt),
        { token: 'tok-a', strategyNames: [timeStrategyName(SESSION_ID)] },
        10 * MIN,
      )
      expect(result.matchedStrategy).assertEqual(timeStrategyName(SESSION_ID))
      const types: string[] = []
      for (const e of result.events) types.push(e.type)
      expect(eventTypes(types)).assertEqual('usageDue,open')

      let current = rt
      let effects: FsmEffect[] = []
      for (const e of result.events) {
        const stepped = step(current, rule, e, CTX)
        current = stepped.runtime
        effects = stepped.effects
      }
      expect(effects.length).assertEqual(1)
      expect(effects[0].type).assertEqual('block')
      expect(effects[0].reason).assertEqual('lockout')
    })

    it('命中目标会话策略:usageDue 触发询问,阶段为 checkIn', 0, () => {
      const rule = makeRule('goal')
      const rt = step(
        { ruleId: 'r1' },
        rule,
        { type: 'startGoal', at: 0, sessionId: SESSION_ID, goalText: '写完周报初稿', intervalMin: 10 },
        CTX,
      ).runtime
      const result = resolveGuardWant(
        makeState(rule, rt),
        { token: 'tok-a', strategyNames: [goalStrategyName(SESSION_ID)] },
        9 * MIN,
      )
      expect(result.matchedStrategy).assertEqual(goalStrategyName(SESSION_ID))

      let current = rt
      for (const e of result.events) current = step(current, rule, e, CTX).runtime
      expect(phaseOf(current, 9 * MIN)).assertEqual('checkIn')
    })
  })
}
