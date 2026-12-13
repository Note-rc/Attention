import { describe, it, expect } from '@ohos/hypium'
import {
  AppState,
  FsmContext,
  GuardPlan,
  GuardRule,
  RuleRuntime,
  StrategyPlan,
  createDefaultRule,
  createDefaultSettings,
  diffStrategies,
  formatClock,
  goalStrategyName,
  planGuard,
  planOperations,
  step,
  timeStrategyName,
} from '../../Index'

// 守护策略规划:空闲 / 锁定 / 时间会话 / 目标会话,以及与系统已有策略的差异

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const SESSION_ID = 'ab12-cd34-ef56'
const MIN = 60000

function makeRule(id: string, tokens: string[], mode: 'time' | 'goal' | 'ask' = 'ask'): GuardRule {
  const rule = createDefaultRule(id, 'dev-test', 0, '短视频')
  rule.mode = mode
  rule.targets = tokens.map((tk) => ({ kind: 'harmony', value: tk, addedAt: 0 }))
  return rule
}

function makeState(rules: GuardRule[], runtimes: RuleRuntime[]): AppState {
  const runtime: Record<string, RuleRuntime> = {}
  for (const rt of runtimes) runtime[rt.ruleId] = rt
  return { rules, runtime, sessions: [], settings: createDefaultSettings('dev-test', 0), deviceId: 'dev-test' }
}

function startTime(rule: GuardRule, at: number, durationMin: number): RuleRuntime {
  return step({ ruleId: rule.id }, rule, { type: 'startTime', at, sessionId: SESSION_ID, durationMin }, CTX).runtime
}

function startGoal(rule: GuardRule, at: number, intervalMin: number): RuleRuntime {
  return step(
    { ruleId: rule.id },
    rule,
    { type: 'startGoal', at, sessionId: SESSION_ID, goalText: '写完周报初稿', intervalMin },
    CTX,
  ).runtime
}

function strategy(name: string, tokens: string[], minutes: number): StrategyPlan {
  return { name, kind: 'inclusiveDuration', restriction: 'trustlist', tokens, totalDurationMin: minutes }
}

export default function guardPlanTest(): void {
  describe('策略命名与时刻格式', () => {
    it('策略名只含字母数字下划线,带 fg_ 前缀', 0, () => {
      expect(timeStrategyName(SESSION_ID)).assertEqual('fg_t_ab12cd34ef56')
      expect(goalStrategyName(SESSION_ID)).assertEqual('fg_g_ab12cd34ef56')
      expect(timeStrategyName('--')).assertEqual('fg_t_x')
    })

    it('策略名不超过 64 个字符', 0, () => {
      let long = ''
      for (let i = 0; i < 100; i++) long += 'a'
      expect(timeStrategyName(long).length).assertEqual(64)
    })

    it('formatClock 按设备时区格式化 HH:mm', 0, () => {
      expect(formatClock(0, 0)).assertEqual('00:00')
      expect(formatClock((23 * 60 + 59) * MIN, 0)).assertEqual('23:59')
      expect(formatClock(0, 480)).assertEqual('08:00')
      expect(formatClock(0, -300)).assertEqual('19:00')
    })
  })

  describe('planGuard', () => {
    it('空闲的规则直接限制其 token', 0, () => {
      const rule = makeRule('r1', ['tok-a', 'tok-b'])
      const plan = planGuard(makeState([rule], []), 1000, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-a,tok-b')
      expect(plan.strategies.length).assertEqual(0)
      expect(plan.truncated).assertFalse()
    })

    it('没有鸿蒙 token、已停用或已删除的规则不参与', 0, () => {
      const none = makeRule('r1', [])
      const disabled = makeRule('r2', ['tok-b'])
      disabled.enabled = false
      const deleted = makeRule('r3', ['tok-c'])
      deleted.deleted = true
      const android = makeRule('r4', [])
      android.targets = [{ kind: 'android', value: 'com.example', addedAt: 0 }]
      const plan = planGuard(makeState([none, disabled, deleted, android], []), 1000, 0)
      expect(plan.blockedTokens.length).assertEqual(0)
      expect(plan.strategies.length).assertEqual(0)
    })

    it('多条规则的 token 取并集并去重', 0, () => {
      const a = makeRule('r1', ['tok-a', 'tok-b'])
      const b = makeRule('r2', ['tok-b', 'tok-c'])
      const plan = planGuard(makeState([a, b], []), 1000, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-a,tok-b,tok-c')
    })

    it('token 超过系统上限时截断并标记', 0, () => {
      const tokens: string[] = []
      for (let i = 0; i < 120; i++) tokens.push(`tok-${i}`)
      const plan = planGuard(makeState([makeRule('r1', tokens)], []), 1000, 0)
      expect(plan.blockedTokens.length).assertEqual(100)
      expect(plan.truncated).assertTrue()
    })

    it('时间会话只限制所选应用,截止时刻固定且不随重新打开而重置', 0, () => {
      const rule = makeRule('r1', ['tok-a'])
      const rt = startTime(rule, 1000, 15)
      const state = makeState([rule], [rt])

      const fresh = planGuard(state, 1000, 0)
      expect(fresh.blockedTokens.length).assertEqual(0)
      expect(fresh.strategies.length).assertEqual(1)
      const s0 = fresh.strategies[0]
      expect(s0.name).assertEqual('fg_t_ab12cd34ef56')
      expect(s0.kind).assertEqual('startEnd')
      expect(s0.restriction).assertEqual('blocklist')
      expect(s0.startTime).assertEqual('00:16')
      expect(s0.endTime).assertEqual('23:59')
      expect(s0.tokens.join(',')).assertEqual('tok-a')

      expect(planGuard(state, 1000 + 61000, 0).strategies[0].startTime).assertEqual(s0.startTime)
      expect(planGuard(state, 1000 + 15 * MIN - 1, 0).strategies[0].startTime).assertEqual(s0.startTime)
    })

    it('跨午夜会话在截止前仍处于放行窗口,使用设备时区', 0, () => {
      const rule = makeRule('r1', ['tok-a'])
      const began = (15 * 60 + 50) * MIN
      const state = makeState([rule], [startTime(rule, began, 15)])
      const strategy = planGuard(state, began + MIN, 480).strategies[0]
      expect(strategy.startTime).assertEqual('00:05')
      expect(strategy.endTime).assertEqual('23:49')
    })

    it('时间会话墙钟已到期但尚未结算时回到直接限制', 0, () => {
      const rule = makeRule('r1', ['tok-a'])
      const state = makeState([rule], [startTime(rule, 0, 5)])
      const plan = planGuard(state, 5 * MIN, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-a')
      expect(plan.strategies.length).assertEqual(0)
    })

    it('锁定期内直接限制', 0, () => {
      const rule = makeRule('r1', ['tok-a'])
      const started = startTime(rule, 0, 5)
      const expired = step(started, rule, { type: 'usageDue', at: 3 * MIN }, CTX).runtime
      expect(expired.lockedUntil !== undefined).assertTrue()
      const plan = planGuard(makeState([rule], [expired]), 4 * MIN, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-a')
      expect(plan.strategies.length).assertEqual(0)
    })

    it('目标会话建起止时间策略,在 nextCheckInAt 的时刻开始打断', 0, () => {
      const rule = makeRule('r1', ['tok-a'], 'goal')
      const state = makeState([rule], [startGoal(rule, 0, 10)])

      const utc = planGuard(state, 1000, 0)
      expect(utc.blockedTokens.length).assertEqual(0)
      expect(utc.strategies.length).assertEqual(1)
      const g = utc.strategies[0]
      expect(g.name).assertEqual('fg_g_ab12cd34ef56')
      expect(g.kind).assertEqual('startEnd')
      expect(g.restriction).assertEqual('blocklist')
      expect(g.startTime).assertEqual('00:10')
      expect(g.endTime).assertEqual('23:59')

      const shanghai = planGuard(state, 1000, 480)
      expect(shanghai.strategies[0].startTime).assertEqual('08:10')
      expect(shanghai.strategies[0].endTime).assertEqual('07:59')
    })

    it('目标会话等待回答时直接限制并撤掉打断策略', 0, () => {
      const rule = makeRule('r1', ['tok-a'], 'goal')
      const started = startGoal(rule, 0, 10)
      const waiting = step(started, rule, { type: 'tick', at: 10 * MIN }, CTX).runtime
      const plan = planGuard(makeState([rule], [waiting]), 10 * MIN, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-a')
      expect(plan.strategies.length).assertEqual(0)
    })

    it('一条规则进行中、另一条空闲时分别处理', 0, () => {
      const a = makeRule('r1', ['tok-a'])
      const b = makeRule('r2', ['tok-b'])
      const plan = planGuard(makeState([a, b], [startTime(a, 0, 15)]), 1000, 0)
      expect(plan.blockedTokens.join(',')).assertEqual('tok-b')
      expect(plan.strategies.length).assertEqual(1)
      expect(plan.strategies[0].tokens.join(',')).assertEqual('tok-a')
    })
  })

  describe('diffStrategies', () => {
    it('新增的策略进入 add', 0, () => {
      const a = strategy('fg_t_a', ['tok-a'], 15)
      const diff = diffStrategies([a], [])
      expect(diff.add.length).assertEqual(1)
      expect(diff.remove.length).assertEqual(0)
      expect(diff.keep.length).assertEqual(0)
    })

    it('定义相同(token 顺序无关)的策略保留', 0, () => {
      const wanted = strategy('fg_t_a', ['tok-a', 'tok-b'], 15)
      const existing = strategy('fg_t_a', ['tok-b', 'tok-a'], 15)
      const diff = diffStrategies([wanted], [existing])
      expect(diff.keep.length).assertEqual(1)
      expect(diff.add.length).assertEqual(0)
      expect(diff.remove.length).assertEqual(0)
    })

    it('定义有变化的策略先删后建', 0, () => {
      const diff = diffStrategies([strategy('fg_t_a', ['tok-a'], 10)], [strategy('fg_t_a', ['tok-a'], 15)])
      expect(diff.remove.join(',')).assertEqual('fg_t_a')
      expect(diff.add.length).assertEqual(1)
      expect(diff.keep.length).assertEqual(0)
    })

    it('带 fg_ 前缀但不再需要的策略被清理,其他前缀的不动', 0, () => {
      const stale = strategy('fg_t_old', ['tok-a'], 5)
      const foreign = strategy('other_x', ['tok-a'], 5)
      const diff = diffStrategies([], [stale, foreign])
      expect(diff.remove.join(',')).assertEqual('fg_t_old')
      expect(diff.add.length).assertEqual(0)
    })
  })

  describe('planOperations', () => {
    function describeOps(plan: GuardPlan, existing: StrategyPlan[]): string {
      const parts: string[] = []
      for (const op of planOperations(plan, existing)) {
        if (op.type === 'setBlockedApps') parts.push(`block[${(op.tokens ?? []).join(',')}]`)
        else if (op.type === 'addStrategy') parts.push(`add:${op.strategy?.name ?? ''}`)
        else parts.push(`${op.type === 'removeStrategy' ? 'remove' : 'start'}:${op.name ?? ''}`)
      }
      return parts.join(' ')
    }

    it('空闲时只设置直接限制', 0, () => {
      const plan: GuardPlan = { blockedTokens: ['tok-a', 'tok-b'], truncated: false, strategies: [] }
      expect(describeOps(plan, [])).assertEqual('block[tok-a,tok-b]')
    })

    it('新会话:添加并启动策略,再撤销直接限制', 0, () => {
      const plan: GuardPlan = {
        blockedTokens: [],
        truncated: false,
        strategies: [strategy('fg_t_a', ['tok-a'], 15)],
      }
      expect(describeOps(plan, [])).assertEqual('add:fg_t_a start:fg_t_a block[]')
    })

    it('策略定义变化:先删旧的再添加启动,不重复删除', 0, () => {
      const plan: GuardPlan = {
        blockedTokens: [],
        truncated: false,
        strategies: [strategy('fg_t_a', ['tok-a'], 10)],
      }
      expect(describeOps(plan, [strategy('fg_t_a', ['tok-a'], 15)])).assertEqual(
        'remove:fg_t_a add:fg_t_a start:fg_t_a block[]',
      )
    })

    it('会话结束:先设置直接限制,最后才清理历史策略', 0, () => {
      const plan: GuardPlan = { blockedTokens: ['tok-a'], truncated: false, strategies: [] }
      expect(describeOps(plan, [strategy('fg_t_a', ['tok-a'], 15)])).assertEqual('block[tok-a] remove:fg_t_a')
    })

    it('未变化的策略只确认启动', 0, () => {
      const same = strategy('fg_t_a', ['tok-a'], 15)
      const plan: GuardPlan = { blockedTokens: [], truncated: false, strategies: [same] }
      expect(describeOps(plan, [same])).assertEqual('start:fg_t_a block[]')
    })
  })
}
