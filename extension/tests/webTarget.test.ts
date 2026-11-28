import { describe, expect, it } from 'vitest'
import {
  escapeRegex,
  findTargetOwner,
  matchRuleTarget,
  matchUrl,
  normalizeWebInput,
  resolveRuleForUrl,
  targetFromUrl,
} from '@/core/webTarget'
import type { GuardRule } from '@/core/types'
import { buildRule, expandTarget, loadVector } from './helpers/vectors'

const vector = loadVector('web-target.json')

function rulesOf(list: object[]): GuardRule[] {
  return list.map((o) => buildRule(vector.baseRule, o))
}

describe('normalizeWebInput - 测试向量', () => {
  for (const c of vector.normalizeCases) {
    it(`${JSON.stringify(c.input)}`, () => {
      const result = normalizeWebInput(c.input)
      expect(result.ok).toBe(c.expect.ok)
      if (c.expect.ok && result.ok) {
        expect(result.host).toBe(c.expect.host)
        expect(result.pathPrefix).toBe(c.expect.pathPrefix)
      } else if (!c.expect.ok && !result.ok) {
        expect(result.reason).toBe(c.expect.reason)
      }
    })
  }
})

describe('matchUrl - 测试向量', () => {
  for (const c of vector.matchCases) {
    it(`${c.target} <- ${c.url}`, () => {
      expect(matchUrl(c.url, expandTarget(c.target))).toBe(c.expect)
    })
  }
})

describe('resolveRuleForUrl - 测试向量', () => {
  const rules = rulesOf(vector.resolveCases.rules)
  for (const c of vector.resolveCases.cases) {
    it(c.url, () => {
      expect(resolveRuleForUrl(rules, c.url)?.id ?? null).toBe(c.expect)
    })
  }
})

describe('findTargetOwner - 测试向量', () => {
  const rules = rulesOf(vector.duplicateCases.rules)
  for (const c of vector.duplicateCases.cases) {
    it(`${c.candidate}${c.excludeRuleId ? ` (排除 ${c.excludeRuleId})` : ''}`, () => {
      expect(findTargetOwner(rules, expandTarget(c.candidate), c.excludeRuleId)?.id ?? null).toBe(c.expect)
    })
  }
})

describe('辅助函数', () => {
  it('targetFromUrl 只取域名', () => {
    expect(targetFromUrl('https://www.bilibili.com/video/BV1xx', 5)).toEqual({
      kind: 'web',
      value: 'bilibili.com',
      label: 'bilibili.com',
      addedAt: 5,
    })
    expect(targetFromUrl('chrome://extensions', 5)).toBeNull()
  })

  it('escapeRegex 转义特殊字符', () => {
    expect(escapeRegex('/a.b+c(d)')).toBe('/a\\.b\\+c\\(d\\)')
    expect(new RegExp(`^${escapeRegex('/a.b+c(d)')}$`).test('/a.b+c(d)')).toBe(true)
    expect(new RegExp(`^${escapeRegex('/a.b')}$`).test('/aXb')).toBe(false)
  })
})

describe('matchRuleTarget', () => {
  const rule = buildRule(vector.baseRule, {
    targets: [
      { kind: 'web', value: 'youtube.com', addedAt: 0 },
      { kind: 'web', value: 'youtube.com', pathPrefix: '/shorts', label: 'youtube.com/shorts', addedAt: 0 },
      { kind: 'web', value: 'bilibili.com', addedAt: 0 },
    ],
  })

  it('返回命中的网站', () => {
    expect(matchRuleTarget(rule, 'https://www.bilibili.com/video/BV1')?.value).toBe('bilibili.com')
  })

  it('多个都命中时取范围最具体的', () => {
    expect(matchRuleTarget(rule, 'https://www.youtube.com/shorts/x')?.pathPrefix).toBe('/shorts')
    expect(matchRuleTarget(rule, 'https://www.youtube.com/watch?v=1')?.pathPrefix).toBeUndefined()
  })

  it('没命中或网址不合法时返回空', () => {
    expect(matchRuleTarget(rule, 'https://zhihu.com/')).toBeNull()
    expect(matchRuleTarget(rule, 'not a url')).toBeNull()
  })
})
