import { describe, it, expect } from '@ohos/hypium'
import {
  AppState,
  FsmContext,
  GuardRule,
  RuleRuntime,
  createDefaultRule,
  createDefaultSettings,
  inboxToEvents,
  nextWakeAt,
  planGuard,
  remainingSeconds,
  resolveGuardWant,
  step,
  usageQuotaOf,
  usedMs,
  usageStrategyName,
  USAGE_SESSION_MAX_MS,
} from '../../Index'

// 按使用量计时的时间会话(鸿蒙 guard 端):额度由系统共享时长策略累计所选应用的前台使用,墙钟不结算。

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const SESSION_ID = 'ab12-cd34-ef56'
const MIN = 60000

function makeRule(): GuardRule {
  const rule = createDefaultRule('r1', 'dev-test', 0, '短视频')
  rule.targets = [{ kind: 'harmony', value: 'tok-a', addedAt: 0 }]
  return rule
}

function makeState(rule: GuardRule, runtime: RuleRuntime): AppState {
  const map: Record<string, RuleRuntime> = {}
  map[rule.id] = runtime
  return { rules: [rule], runtime: map, sessions: [], settings: createDefaultSettings('dev-test', 0), deviceId: 'dev-test' }
}

function startUsage(rule: GuardRule, at: number, durationMin: number): RuleRuntime {
  return step({ ruleId: rule.id }, rule, { type: 'startTime', at, sessionId: SESSION_ID, durationMin, byUsage: true }, CTX).runtime
}

export default function usageSessionTest(): void {
  describe('按使用量计时的会话状态机', () => {
    it('startTime 带 byUsage 记录额度,deadlineAt 只是兜底时限', 0, () => {
      const rule = makeRule()
      const rt = startUsage(rule, 1000, 15)
      expect(rt.session?.usageQuotaMin).assertEqual(15)
      expect(rt.session?.deadlineAt).assertEqual(1000 + USAGE_SESSION_MAX_MS)
      expect(rt.session?.mode).assertEqual('time')
    })

    it('不带 byUsage 的会话仍是墙钟计时,不记录额度', 0, () => {
      const rule = makeRule()
      const rt = step({ ruleId: rule.id }, rule, { type: 'startTime', at: 1000, sessionId: SESSION_ID, durationMin: 15 }, CTX).runtime
      expect(rt.session?.usageQuotaMin === undefined).assertTrue()
      expect(rt.session?.deadlineAt).assertEqual(1000 + 15 * MIN)
    })

    it('墙钟超过额度不会结算,会话继续进行', 0, () => {
      const rule = makeRule()
      const rt = startUsage(rule, 0, 5)
      const result = step(rt, rule, { type: 'tick', at: 60 * MIN }, CTX)
      expect(result.runtime.session?.status).assertEqual('active')
      expect(result.runtime.lockedUntil === undefined).assertTrue()
      expect(result.effects.length).assertEqual(0)
    })

    it('额度用尽(usageDue)以回调时刻结算并进入冷静期', 0, () => {
      const rule = makeRule()
      const rt = startUsage(rule, 0, 5)
      const result = step(rt, rule, { type: 'usageDue', at: 30 * MIN }, CTX)
      expect(result.runtime.session === undefined).assertTrue()
      expect(result.runtime.lockedUntil).assertEqual(30 * MIN + rule.lockoutMin * MIN)
      let ended = 0
      for (const effect of result.effects) {
        if (effect.type === 'sessionEnded') {
          ended++
          expect(effect.session?.status).assertEqual('expired')
          expect(effect.session?.endedAt).assertEqual(30 * MIN)
        }
      }
      expect(ended).assertEqual(1)
    })

    it('重复的 usageDue 幂等', 0, () => {
      const rule = makeRule()
      const first = step(startUsage(rule, 0, 5), rule, { type: 'usageDue', at: 30 * MIN }, CTX)
      const second = step(first.runtime, rule, { type: 'usageDue', at: 31 * MIN }, CTX)
      expect(second.runtime.lockedUntil).assertEqual(first.runtime.lockedUntil)
      expect(second.effects.length).assertEqual(0)
    })

    it('超过兜底时限仍没用满额度:按普通结束,不进冷静期', 0, () => {
      const rule = makeRule()
      const rt = startUsage(rule, 0, 5)
      const result = step(rt, rule, { type: 'tick', at: USAGE_SESSION_MAX_MS + 1 }, CTX)
      expect(result.runtime.session === undefined).assertTrue()
      expect(result.runtime.lockedUntil === undefined).assertTrue()
      let status = ''
      for (const effect of result.effects) {
        if (effect.type === 'sessionEnded') status = effect.session?.status ?? ''
        expect(effect.type === 'block').assertFalse()
      }
      expect(status).assertEqual('ended')
    })

    it('nextWakeAt 指向兜底时限,界面不会因额度到点而提前结算', 0, () => {
      const rule = makeRule()
      const rt = startUsage(rule, 0, 5)
      expect(nextWakeAt(rt, rule)).assertEqual(USAGE_SESSION_MAX_MS)
    })

    it('使用时长按额度封顶', 0, () => {
      const rule = makeRule()
      const result = step(startUsage(rule, 0, 5), rule, { type: 'usageDue', at: 30 * MIN }, CTX)
      let used = -1
      for (const effect of result.effects) {
        if (effect.type === 'sessionEnded' && effect.session !== undefined) used = usedMs(effect.session, 30 * MIN)
      }
      expect(used).assertEqual(5 * MIN)
    })
  })

  describe('按使用量计时的界面辅助与规划', () => {
    it('没有墙钟倒计时,额度可读取', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 15))
      expect(remainingSeconds(state, 'r1', 1000)).assertEqual(0)
      expect(usageQuotaOf(state, 'r1')).assertEqual(15)
    })

    it('墙钟会话没有额度', 0, () => {
      const rule = makeRule()
      const rt = step({ ruleId: rule.id }, rule, { type: 'startTime', at: 0, sessionId: SESSION_ID, durationMin: 15 }, CTX).runtime
      expect(usageQuotaOf(makeState(rule, rt), 'r1') === undefined).assertTrue()
      expect(remainingSeconds(makeState(rule, rt), 'r1', 0)).assertEqual(900)
    })

    it('planGuard:共享时长 + 许可清单(所选应用),不再摘用直接限制', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 15))
      const plan = planGuard(state, 40 * MIN, 0)
      expect(plan.blockedTokens.length).assertEqual(0)
      expect(plan.strategies.length).assertEqual(1)
      const s = plan.strategies[0]
      expect(s.name).assertEqual(usageStrategyName(SESSION_ID))
      expect(s.name).assertEqual('fg_u_ab12cd34ef56')
      expect(s.kind).assertEqual('inclusiveDuration')
      expect(s.restriction).assertEqual('trustlist')
      expect(s.totalDurationMin).assertEqual(15)
      expect(s.tokens.join(',')).assertEqual('tok-a')
    })

    it('planGuard:额度固定,墙钟推进后策略定义不变(重新打开 App 不会重置额度)', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 15))
      const early = planGuard(state, MIN, 0).strategies[0]
      const late = planGuard(state, 600 * MIN, 0).strategies[0]
      expect(late.totalDurationMin).assertEqual(early.totalDurationMin)
      expect(late.name).assertEqual(early.name)
    })

    it('planGuard:兜底时限已过但尚未结算时回到直接限制', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 15))
      const plan = planGuard(state, USAGE_SESSION_MAX_MS, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-a')
      expect(plan.strategies.length).assertEqual(0)
    })

    it('planGuard:额度超过系统上限时封顶 1440 分钟', 0, () => {
      const rule = makeRule()
      rule.durationOptionsMin.push(5000)
      const state = makeState(rule, startUsage(rule, 0, 5000))
      expect(planGuard(state, MIN, 0).strategies[0].totalDurationMin).assertEqual(1440)
    })
  })

  describe('按使用量计时的回流', () => {
    it('inbox:额度用尽的 start 回调按回调时刻结算', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 5))
      const result = inboxToEvents(state, [{ kind: 'start', name: usageStrategyName(SESSION_ID), at: 20 * MIN, note: '' }])
      expect(result.ruleEvents.length).assertEqual(1)
      expect(result.ruleEvents[0].events[0].type).assertEqual('usageDue')
      expect(result.ruleEvents[0].events[0].at).assertEqual(20 * MIN)
    })

    it('want:拦截页的 strategyNames 含用量策略名时先送 usageDue 再送 open', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 5))
      const resolution = resolveGuardWant(state, { token: 'tok-a', strategyNames: [usageStrategyName(SESSION_ID)] }, 20 * MIN)
      expect(resolution.matchedStrategy).assertEqual('fg_u_ab12cd34ef56')
      expect(resolution.events.map((e) => e.type).join(',')).assertEqual('usageDue,open')
    })

    it('want:没带策略名(直接限制触发的拦截页)只送 open', 0, () => {
      const rule = makeRule()
      const state = makeState(rule, startUsage(rule, 0, 5))
      const resolution = resolveGuardWant(state, { token: 'tok-a', strategyNames: [] }, 20 * MIN)
      expect(resolution.events.map((e) => e.type).join(',')).assertEqual('open')
    })
  })
}
