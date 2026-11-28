import { describe, expect, it } from 'vitest'
import { applyDueSettings, applyDuePending, effectiveView, planRuleEdit, planSettingsEdit } from '@/core/ruleChange'
import { buildRule, buildSettings, expandTargetsDeep, expectSubset, loadVector } from './helpers/vectors'

const vector = loadVector('rule-change.json')

describe('规则修改 planRuleEdit - 测试向量', () => {
  for (const c of vector.cases) {
    it(c.name, () => {
      const current = c.current === null ? null : buildRule(vector.baseRule, c.current)
      const draft = buildRule(vector.baseRule, c.draft)
      const result = planRuleEdit(current, draft, c.now, c.ctx)
      expectSubset(expandTargetsDeep(c.expect.rule), result)
    })
  }
})

describe('applyDuePending - 测试向量', () => {
  for (const c of vector.dueCases) {
    it(c.name, () => {
      const result = applyDuePending(buildRule(vector.baseRule, c.rule), c.now)
      expectSubset(expandTargetsDeep(c.expect), result)
    })
  }
})

describe('effectiveView - 测试向量', () => {
  for (const c of vector.viewCases) {
    it(c.name, () => {
      expectSubset(c.expect, effectiveView(buildRule(vector.baseRule, c.rule)))
    })
  }
})

describe('planSettingsEdit - 测试向量', () => {
  for (const c of vector.settingsCases) {
    it(c.name, () => {
      const current = buildSettings(vector.baseSettings, c.current)
      const draft = buildSettings(vector.baseSettings, c.draft)
      expectSubset(c.expect, planSettingsEdit(current, draft, c.now, c.ctx))
    })
  }
})

describe('applyDueSettings - 测试向量', () => {
  for (const c of vector.settingsDueCases) {
    it(c.name, () => {
      expectSubset(c.expect, applyDueSettings(buildSettings(vector.baseSettings, c.settings), c.now))
    })
  }
})

describe('规则修改性质', () => {
  const base = buildRule(vector.baseRule, {})
  const ctx = { deviceId: 'dev-a', cooldownMin: 10 }

  it('草稿与当前完全相同时原样返回,不刷新 updatedAt', () => {
    const result = planRuleEdit(base, { ...base }, 5000, ctx)
    expect(result).toBe(base)
  })

  it('先放宽、再原样保存,待生效时间不被重置', () => {
    const first = planRuleEdit(base, { ...base, lockoutMin: 10 }, 1000, ctx)
    expect(first.pendingChange?.effectiveAt).toBe(601000)
    // 界面用 effectiveView 作为表单初始值,不改直接保存
    const second = planRuleEdit(first, effectiveView(first), 300000, ctx)
    expect(second.pendingChange?.effectiveAt).toBe(601000)
  })

  it('到点后应用待生效改动,结果等价于直接放宽', () => {
    const edited = planRuleEdit(base, { ...base, lockoutMin: 10, enabled: false }, 1000, ctx)
    const applied = applyDuePending(edited, 601000)
    expect(applied.lockoutMin).toBe(10)
    expect(applied.enabled).toBe(false)
    expect(applied.pendingChange).toBeUndefined()
  })

  it('不修改传入的规则', () => {
    const snapshot = structuredClone(base)
    planRuleEdit(base, { ...base, lockoutMin: 10, targets: [] }, 1000, ctx)
    expect(base).toEqual(snapshot)
  })
})
