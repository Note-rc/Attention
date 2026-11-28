import { describe, expect, it } from 'vitest'
import { createDefaultRule } from '@/core/constants'
import type { GuardRule, RuleRuntime } from '@/core/types'
import { buildDnrRules, regexFor } from '@/engine/dnr'
import { buildPageUrl, parsePageParams, safeHttpUrl } from '@/engine/pageUrl'

const BASE = 'chrome-extension://abc/gate.html'

describe('pageUrl', () => {
  it('原始地址带查询串和锚点也能原样取回', () => {
    const target = 'https://www.youtube.com/watch?v=abc&t=10s&list=x#frag'
    const href = buildPageUrl(BASE, 'r1', target, { ended: 'completed' })
    const p = parsePageParams(href)
    expect(p.ruleId).toBe('r1')
    expect(p.url).toBe(target)
    expect(p.extra.get('ended')).toBe('completed')
    expect(p.extra.has('rule')).toBe(false)
  })

  it('declarativeNetRequest 的 \\0 替换结果与约定的格式一致', () => {
    const original = 'https://example.com/a?b=1&url=zzz#h'
    const substituted = `${BASE}?rule=r1&url=${original}`
    expect(parsePageParams(substituted)).toMatchObject({ ruleId: 'r1', url: original })
  })

  it('缺少 url 参数时返回空字符串', () => {
    expect(parsePageParams(`${BASE}?rule=r1`)).toMatchObject({ ruleId: 'r1', url: '' })
    expect(parsePageParams(BASE).ruleId).toBeNull()
  })

  it('跳转前只放行 http(s)', () => {
    expect(safeHttpUrl('https://a.com/x?y=1#z')).toBe('https://a.com/x?y=1#z')
    expect(safeHttpUrl('http://a.com')).toBe('http://a.com/')
    for (const bad of [
      'javascript:alert(1)',
      'JaVaScRiPt:alert(1)',
      'data:text/html,<script>alert(1)</script>',
      'chrome://settings',
      'chrome-extension://abc/options.html',
      'file:///etc/passwd',
      '//evil.com',
      '',
      'not a url',
    ]) {
      expect(safeHttpUrl(bad), bad).toBeNull()
    }
  })
})

describe('dnr', () => {
  const pages = { gate: 'chrome-extension://x/gate.html', blocked: 'chrome-extension://x/blocked.html' }
  const rule = (over: Partial<GuardRule>): GuardRule => ({ ...createDefaultRule('r1', 'd', 0), ...over })

  it('无路径限制时匹配全部 http(s) 地址,路径前缀按路径段匹配', () => {
    expect(new RegExp(regexFor({})).test('https://a.com/anything?x=1')).toBe(true)
    const re = new RegExp(regexFor({ pathPrefix: '/shorts' }))
    expect(re.test('https://youtube.com/shorts')).toBe(true)
    expect(re.test('https://youtube.com/shorts/abc')).toBe(true)
    expect(re.test('https://youtube.com/shorts?x=1')).toBe(true)
    expect(re.test('https://youtube.com/shortsfoo')).toBe(false)
    expect(re.test('https://youtube.com/watch?v=/shorts')).toBe(false)
  })

  it('路径前缀里的正则特殊字符会被转义', () => {
    const re = new RegExp(regexFor({ pathPrefix: '/a.b' }))
    expect(re.test('https://x.com/a.b/c')).toBe(true)
    expect(re.test('https://x.com/aXb/c')).toBe(false)
  })

  it('三种状态:守门 / 放行 / 锁定', () => {
    const r = rule({ targets: [{ kind: 'web', value: 'youtube.com', addedAt: 0 }] })
    const redirectOf = (rt: Record<string, RuleRuntime>, now = 1000) => {
      const [spec] = buildDnrRules([r], rt, now, pages)
      return spec
    }
    expect(redirectOf({}).action).toMatchObject({ redirect: { regexSubstitution: expect.stringContaining('gate.html') } })
    expect(redirectOf({ r1: { ruleId: 'r1', lockedUntil: 5000 } }).action).toMatchObject({
      redirect: { regexSubstitution: expect.stringContaining('blocked.html') },
    })
    // 锁定已过期按未锁定处理
    expect(redirectOf({ r1: { ruleId: 'r1', lockedUntil: 500 } }).action).toMatchObject({
      redirect: { regexSubstitution: expect.stringContaining('gate.html') },
    })
    const session = { id: 's', ruleId: 'r1', mode: 'time', startedAt: 0, checkIns: [], status: 'active' } as unknown as RuleRuntime['session']
    expect(redirectOf({ r1: { ruleId: 'r1', session } }).action).toEqual({ type: 'allow' })
  })

  it('子路径规则的放行优先级高于整站规则的重定向', () => {
    const whole = rule({ id: 'a', targets: [{ kind: 'web', value: 'youtube.com', addedAt: 0 }] })
    const shorts = rule({ id: 'b', targets: [{ kind: 'web', value: 'youtube.com', pathPrefix: '/shorts', addedAt: 0 }] })
    const session = { id: 's', ruleId: 'b', mode: 'time', startedAt: 0, checkIns: [], status: 'active' } as unknown as RuleRuntime['session']
    const specs = buildDnrRules([whole, shorts], { b: { ruleId: 'b', session } }, 1000, pages)
    const allow = specs.find((s) => s.action.type === 'allow')
    const redirect = specs.find((s) => s.action.type === 'redirect')
    expect(allow && redirect && allow.priority > redirect.priority).toBe(true)
  })

  it('已禁用或已删除的规则和非网站目标不生成规则;规则编号从 1 连续递增', () => {
    const rules = [
      rule({ id: 'a', enabled: false, targets: [{ kind: 'web', value: 'a.com', addedAt: 0 }] }),
      rule({ id: 'b', deleted: true, targets: [{ kind: 'web', value: 'b.com', addedAt: 0 }] }),
      rule({
        id: 'c',
        targets: [
          { kind: 'android', value: 'com.x', addedAt: 0 },
          { kind: 'web', value: 'c.com', addedAt: 0 },
          { kind: 'web', value: 'd.com', addedAt: 0 },
        ],
      }),
    ]
    const specs = buildDnrRules(rules, {}, 0, pages)
    expect(specs.map((s) => s.id)).toEqual([1, 2])
    expect(specs.map((s) => s.condition.requestDomains[0])).toEqual(['c.com', 'd.com'])
  })
})
