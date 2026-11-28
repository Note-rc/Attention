import { describe, expect, it } from 'vitest'
import { nextWakeAt, phaseOf, step } from '@/core/fsm'
import type { RuleRuntime } from '@/core/types'
import { buildRule, buildSession, expectSubset, loadVector } from './helpers/vectors'

const vector = loadVector('fsm.json')

describe('会话状态机 - 测试向量', () => {
  for (const c of vector.cases) {
    it(c.name, () => {
      const rule = buildRule(vector.baseRule, c.rule ?? {})
      const ctx = c.ctx ?? vector.ctx
      let runtime: RuleRuntime = { ruleId: rule.id }
      c.steps.forEach((s: { event: { type: string; at: number }; expect: { effects: unknown[]; runtime?: unknown } }, i: number) => {
        const label = `步骤 ${i + 1}: ${s.event.type}@${s.event.at}`
        const result = step(runtime, rule, s.event as never, ctx)
        expectSubset(s.expect.effects, result.effects, `${label} effects`)
        if (s.expect.runtime) expectSubset(s.expect.runtime, result.runtime, `${label} runtime`)
        runtime = result.runtime
      })
    })
  }
})

describe('nextWakeAt - 测试向量', () => {
  for (const c of vector.wakeCases) {
    it(c.name, () => {
      const rule = buildRule(vector.baseRule, c.rule ?? {})
      const runtime: RuleRuntime = { ...c.runtime }
      if (c.runtime.session) runtime.session = buildSession(c.runtime.session)
      expect(nextWakeAt(runtime, rule)).toBe(c.expect)
    })
  }
})

describe('状态机性质', () => {
  it('不修改传入的运行态和规则', () => {
    const rule = buildRule(vector.baseRule, { mode: 'goal' })
    const runtime: RuleRuntime = { ruleId: rule.id }
    const started = step(
      runtime,
      rule,
      { type: 'startGoal', at: 0, sessionId: 's1', goalText: '写完周报初稿', intervalMin: 10 },
      vector.ctx,
    )
    const snapshotRuntime = structuredClone(started.runtime)
    const snapshotRule = structuredClone(rule)
    step(started.runtime, rule, { type: 'tick', at: 600000 }, vector.ctx)
    step(started.runtime, rule, { type: 'leave', at: 1000 }, vector.ctx)
    expect(started.runtime).toEqual(snapshotRuntime)
    expect(rule).toEqual(snapshotRule)
  })

  it('同样的输入得到同样的输出(确定性)', () => {
    const rule = buildRule(vector.baseRule, {})
    const event = { type: 'startTime', at: 1000, sessionId: 's1', durationMin: 15 } as const
    const a = step({ ruleId: rule.id }, rule, event, vector.ctx)
    const b = step({ ruleId: rule.id }, rule, event, vector.ctx)
    expect(a).toEqual(b)
  })

  it('phaseOf 反映运行态', () => {
    const rule = buildRule(vector.baseRule, { mode: 'goal' })
    let rt: RuleRuntime = { ruleId: rule.id }
    expect(phaseOf(rt, 0)).toBe('idle')
    rt = step(rt, rule, { type: 'startGoal', at: 0, sessionId: 's1', goalText: '写完周报初稿', intervalMin: 10 }, vector.ctx).runtime
    expect(phaseOf(rt, 1000)).toBe('goalSession')
    rt = step(rt, rule, { type: 'tick', at: 600000 }, vector.ctx).runtime
    expect(phaseOf(rt, 600000)).toBe('checkIn')
    expect(phaseOf({ ruleId: 'r1', lockedUntil: 5000 }, 1000)).toBe('blocked')
    expect(phaseOf({ ruleId: 'r1', lockedUntil: 5000 }, 5000)).toBe('idle')
  })
})

describe('会话记录触发的网站', () => {
  const rule = buildRule(vector.baseRule, { mode: 'ask' })
  const start = (extra: object) =>
    step({ ruleId: rule.id }, rule, { type: 'startTime', at: 1000, sessionId: 's1', durationMin: 15, ...extra } as never, vector.ctx).runtime
      .session

  it('事件带了网站就写进会话', () => {
    expect(start({ targetValue: 'bilibili.com', targetLabel: 'bilibili.com' })).toMatchObject({
      targetValue: 'bilibili.com',
      targetLabel: 'bilibili.com',
    })
  })

  it('没带或为空串时不写字段(跨端测试向量按“没有这个键”比较)', () => {
    const none = start({})
    expect('targetValue' in (none ?? {})).toBe(false)
    expect('targetLabel' in (none ?? {})).toBe(false)
    const blank = start({ targetValue: '', targetLabel: '' })
    expect('targetValue' in (blank ?? {})).toBe(false)
  })

  it('目标会话同样记录', () => {
    const goalRule = buildRule(vector.baseRule, { mode: 'goal' })
    const session = step(
      { ruleId: goalRule.id },
      goalRule,
      { type: 'startGoal', at: 0, sessionId: 's1', goalText: '写完周报初稿', intervalMin: 10, targetValue: 'zhihu.com' },
      vector.ctx,
    ).runtime.session
    expect(session).toMatchObject({ targetValue: 'zhihu.com' })
  })
})
