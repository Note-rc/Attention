import { describe, it, expect } from '@ohos/hypium'
import { FsmContext, GuardRule, RuleRuntime, nextWakeAt, phaseOf, step } from '../../Index'
import { FSM_MANAGED_VECTOR, FSM_VECTOR } from './vectors/VectorData'
import {
  asArray,
  asNumber,
  asRecord,
  asString,
  buildContext,
  buildEvent,
  buildRule,
  buildRuntime,
  field,
  mismatchText,
  parseJson,
  toJson,
} from './VectorHarness'

// 会话状态机:跑与 Chrome / Android / iOS 同一份 docs/spec/test-vectors/fsm.json 与 fsm-managed.json

function registerVector(suiteName: string, text: string): void {
  const vector = asRecord(parseJson(text))
  const baseRule = vector['baseRule']
  const defaultCtx: FsmContext = buildContext(vector['ctx'])

  describe(`${suiteName} 状态机用例`, () => {
    for (const raw of asArray(vector['cases'])) {
      const c = asRecord(raw)
      it(asString(c['name']), 0, () => {
        const rule: GuardRule = buildRule(baseRule, field(c, 'rule'))
        const ctxRaw = field(c, 'ctx')
        const ctx: FsmContext = ctxRaw === undefined ? defaultCtx : buildContext(ctxRaw)
        let runtime: RuleRuntime = { ruleId: rule.id }
        const steps = asArray(c['steps'])
        for (let i = 0; i < steps.length; i++) {
          const st = asRecord(steps[i])
          const event = buildEvent(st['event'])
          const label = `步骤 ${i + 1}: ${event.type}@${event.at}`
          const result = step(runtime, rule, event, ctx)
          const expectation = asRecord(st['expect'])
          expect(mismatchText(`${label} effects`, expectation['effects'], toJson(result.effects))).assertEqual('')
          const expRuntime = field(expectation, 'runtime')
          if (expRuntime !== undefined) {
            expect(mismatchText(`${label} runtime`, expRuntime, toJson(result.runtime))).assertEqual('')
          }
          runtime = result.runtime
        }
      })
    }
  })

  const wakeCases = field(vector, 'wakeCases')
  if (wakeCases === undefined) return
  describe(`${suiteName} nextWakeAt 用例`, () => {
    for (const raw of asArray(wakeCases)) {
      const c = asRecord(raw)
      it(asString(c['name']), 0, () => {
        const rule: GuardRule = buildRule(baseRule, field(c, 'rule'))
        const runtime = buildRuntime(c['runtime'])
        const actual = nextWakeAt(runtime, rule)
        const expected = c['expect']
        if (expected === null) {
          expect(actual === null).assertTrue()
        } else {
          expect(actual).assertEqual(asNumber(expected))
        }
      })
    }
  })
}

export default function fsmVectorTest(): void {
  registerVector('fsm.json', FSM_VECTOR)
  registerVector('fsm-managed.json', FSM_MANAGED_VECTOR)

  describe('状态机性质', () => {
    const vector = asRecord(parseJson(FSM_VECTOR))
    const ctx: FsmContext = buildContext(vector['ctx'])

    it('不修改传入的运行态和规则', 0, () => {
      const rule = buildRule(vector['baseRule'], parseJson('{"mode":"goal"}'))
      const started = step(
        { ruleId: rule.id },
        rule,
        { type: 'startGoal', at: 0, sessionId: 's1', goalText: '写完周报初稿', intervalMin: 10 },
        ctx,
      )
      const runtimeBefore = JSON.stringify(started.runtime)
      const ruleBefore = JSON.stringify(rule)
      step(started.runtime, rule, { type: 'tick', at: 600000 }, ctx)
      step(started.runtime, rule, { type: 'leave', at: 1000 }, ctx)
      step(started.runtime, rule, { type: 'usageDue', at: 5000 }, ctx)
      expect(JSON.stringify(started.runtime)).assertEqual(runtimeBefore)
      expect(JSON.stringify(rule)).assertEqual(ruleBefore)
    })

    it('同样的输入得到同样的输出(确定性)', 0, () => {
      const rule = buildRule(vector['baseRule'], undefined)
      const event = buildEvent(parseJson('{"type":"startTime","at":1000,"sessionId":"s1","durationMin":15}'))
      const a = step({ ruleId: rule.id }, rule, event, ctx)
      const b = step({ ruleId: rule.id }, rule, event, ctx)
      expect(JSON.stringify(a)).assertEqual(JSON.stringify(b))
    })

    it('phaseOf 反映运行态', 0, () => {
      const rule = buildRule(vector['baseRule'], parseJson('{"mode":"goal"}'))
      let runtime: RuleRuntime = { ruleId: rule.id }
      expect(phaseOf(runtime, 0)).assertEqual('idle')
      runtime = step(
        runtime,
        rule,
        { type: 'startGoal', at: 0, sessionId: 's1', goalText: '写完周报初稿', intervalMin: 10 },
        ctx,
      ).runtime
      expect(phaseOf(runtime, 1000)).assertEqual('goalSession')
      runtime = step(runtime, rule, { type: 'tick', at: 600000 }, ctx).runtime
      expect(phaseOf(runtime, 600000)).assertEqual('checkIn')
      expect(phaseOf({ ruleId: 'r1', lockedUntil: 5000 }, 1000)).assertEqual('blocked')
      expect(phaseOf({ ruleId: 'r1', lockedUntil: 5000 }, 5000)).assertEqual('idle')
    })
  })
}
