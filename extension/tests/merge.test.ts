import { describe, expect, it } from 'vitest'
import { mergeRules, mergeSessions, mergeSettings, pickNewer } from '@/core/merge'
import { buildRule, buildSession, buildSettings, expectSubset, loadVector } from './helpers/vectors'

const vector = loadVector('merge.json')

describe('mergeRules - 测试向量', () => {
  for (const c of vector.ruleCases) {
    it(c.name, () => {
      const local = c.local.map((o: object) => buildRule(vector.baseRule, o))
      const remote = c.remote.map((o: object) => buildRule(vector.baseRule, o))
      const result = mergeRules(local, remote, c.now, c.ctx)
      expectSubset(
        c.expect.map((e: object) => buildRuleExpect(e)),
        result,
      )
      // 幂等:再合并一次同样的远端数据,结果不变
      expect(mergeRules(result, remote, c.now + 1, c.ctx)).toEqual(result)
    })
  }
})

// 期望里的目标简写要展开,其余字段原样
function buildRuleExpect(e: object): object {
  return buildRule({}, e)
}

describe('mergeSessions - 测试向量', () => {
  for (const c of vector.sessionCases) {
    it(c.name, () => {
      const local = c.local.map((o: object) => buildSession(o, vector.baseSession))
      const remote = c.remote.map((o: object) => buildSession(o, vector.baseSession))
      const result = mergeSessions(local, remote)
      expectSubset(c.expect, result)
      expect(mergeSessions(result, remote)).toEqual(result)
    })
  }
})

describe('mergeSettings - 测试向量', () => {
  for (const c of vector.settingsCases) {
    it(c.name, () => {
      const local = buildSettings(vector.baseSettings, c.local)
      const remote = buildSettings(vector.baseSettings, c.remote)
      expectSubset(c.expect, mergeSettings(local, remote, c.now))
    })
  }
})

describe('pickNewer', () => {
  const a = { updatedAt: 100, deviceId: 'dev-a', schemaVersion: 1, deleted: false }
  const b = { updatedAt: 100, deviceId: 'dev-b', schemaVersion: 1, deleted: false }
  const c = { updatedAt: 200, deviceId: 'dev-a', schemaVersion: 1, deleted: false }

  it('结果与参数顺序无关', () => {
    expect(pickNewer(a, b)).toBe(b)
    expect(pickNewer(b, a)).toBe(b)
    expect(pickNewer(a, c)).toBe(c)
    expect(pickNewer(c, a)).toBe(c)
  })

  it('完全相同时取第一个', () => {
    const a2 = { ...a }
    expect(pickNewer(a, a2)).toBe(a)
  })
})
