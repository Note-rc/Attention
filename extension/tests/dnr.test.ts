import { describe, expect, it } from 'vitest'
import { createDefaultRule } from '@/core/constants'
import { resolveRuleForUrl, specificity } from '@/core/webTarget'
import type { GuardRule, GuardTarget, RuleRuntime } from '@/core/types'
import { buildDnrRules } from '@/engine/dnr'
import type { DnrRuleSpec } from '@/engine/types'

const NOW = 1_000_000
const PAGES = { gate: 'chrome-extension://t/gate.html', blocked: 'chrome-extension://t/blocked.html' }

const web = (value: string, pathPrefix?: string): GuardTarget => ({ kind: 'web', value, pathPrefix, addedAt: 0 })

function rule(id: string, targets: GuardTarget[]): GuardRule {
  return { ...createDefaultRule(id, 'dev', 0), name: id, targets }
}

const sessionRt = (ruleId: string): RuleRuntime => ({
  ruleId,
  session: {
    id: `s-${ruleId}`,
    ruleId,
    mode: 'time',
    startedAt: NOW,
    deadlineAt: NOW + 60_000,
    checkIns: [],
    status: 'active',
    deviceId: 'dev',
    schemaVersion: 1,
    updatedAt: NOW,
    deleted: false,
  },
})

const lockedRt = (ruleId: string): RuleRuntime => ({ ruleId, lockedUntil: NOW + 60_000 })

/** 浏览器会对一个地址选出优先级最高的规则;同优先级时放行优先于重定向 */
function decide(specs: DnrRuleSpec[], url: string): string {
  const u = new URL(url)
  const hits = specs.filter((s) => {
    const domainOk = s.condition.requestDomains.some((d) => u.hostname === d || u.hostname.endsWith(`.${d}`))
    return domainOk && new RegExp(s.condition.regexFilter).test(url)
  })
  if (hits.length === 0) return 'none'
  const top = Math.max(...hits.map((h) => h.priority))
  const best = hits.filter((h) => h.priority === top)
  const pick = best.find((h) => h.action.type === 'allow') ?? best[0]
  if (pick.action.type === 'allow') return 'allow'
  const to = pick.action.redirect.regexSubstitution
  return `${to.includes('blocked.html') ? 'blocked' : 'gate'}:${to.match(/rule=([^&]+)/)?.[1]}`
}

describe('buildDnrRules', () => {
  it('没有会话时重定向到守门页,锁定时重定向到拦截页,有会话时放行', () => {
    const rules = [rule('a', [web('a.com')]), rule('b', [web('b.com')]), rule('c', [web('c.com')])]
    const specs = buildDnrRules(rules, { b: lockedRt('b'), c: sessionRt('c') }, NOW, PAGES)
    expect(decide(specs, 'https://a.com/x')).toBe('gate:a')
    expect(decide(specs, 'https://b.com/x')).toBe('blocked:b')
    expect(decide(specs, 'https://c.com/x')).toBe('allow')
  })

  it('放行和重定向使用同一套优先级,放行不会抬高优先级', () => {
    const rules = [rule('a', [web('a.com')])]
    const [idle] = buildDnrRules(rules, {}, NOW, PAGES)
    const [active] = buildDnrRules(rules, { a: sessionRt('a') }, NOW, PAGES)
    expect(active.priority).toBe(idle.priority)
    expect(idle.priority).toBe(1 + specificity(web('a.com')))
  })

  describe('范围重叠:同一个地址只由最具体的目标所属规则决定', () => {
    const wide = rule('wide', [web('youtube.com')])
    const narrow = rule('narrow', [web('youtube.com', '/shorts')])
    const rules = [wide, narrow]
    const shorts = 'https://www.youtube.com/shorts/abc'
    const watch = 'https://www.youtube.com/watch?v=1'

    it('范围大的有会话时,范围小的仍然守门', () => {
      const specs = buildDnrRules(rules, { wide: sessionRt('wide') }, NOW, PAGES)
      expect(decide(specs, shorts)).toBe('gate:narrow')
      expect(decide(specs, watch)).toBe('allow')
    })

    it('范围大的有会话时,范围小的被锁定仍然拦截', () => {
      const specs = buildDnrRules(rules, { wide: sessionRt('wide'), narrow: lockedRt('narrow') }, NOW, PAGES)
      expect(decide(specs, shorts)).toBe('blocked:narrow')
      expect(decide(specs, watch)).toBe('allow')
    })

    it('范围小的有会话时放行,范围大的守门或锁定不影响它', () => {
      const idle = buildDnrRules(rules, { narrow: sessionRt('narrow') }, NOW, PAGES)
      expect(decide(idle, shorts)).toBe('allow')
      expect(decide(idle, watch)).toBe('gate:wide')

      const locked = buildDnrRules(rules, { narrow: sessionRt('narrow'), wide: lockedRt('wide') }, NOW, PAGES)
      expect(decide(locked, shorts)).toBe('allow')
      expect(decide(locked, watch)).toBe('blocked:wide')
    })

    it('子域名规则比主域名规则具体', () => {
      const specs = buildDnrRules(
        [rule('yt', [web('youtube.com')]), rule('music', [web('music.youtube.com')])],
        { yt: sessionRt('yt') },
        NOW,
        PAGES,
      )
      expect(decide(specs, 'https://music.youtube.com/')).toBe('gate:music')
      expect(decide(specs, 'https://www.youtube.com/')).toBe('allow')
    })

    it('嵌套的路径前缀:更长的路径更具体,不会因为得分相同被放行压过', () => {
      const outer = rule('outer', [web('github.com', '/orgs')])
      const inner = rule('inner', [web('github.com', '/orgs/foo')])
      const specs = buildDnrRules([outer, inner], { outer: sessionRt('outer') }, NOW, PAGES)
      expect(decide(specs, 'https://github.com/orgs/foo/repos')).toBe('gate:inner')
      expect(decide(specs, 'https://github.com/orgs/bar')).toBe('allow')
    })

    it('拦截规则的决定与 resolveRuleForUrl 归属一致(与规则顺序无关)', () => {
      const all = [
        rule('r1', [web('github.com', '/orgs/foo')]),
        rule('r2', [web('github.com', '/orgs')]),
        rule('r3', [web('github.com')]),
        rule('r4', [web('gist.github.com')]),
      ]
      const urls = [
        'https://github.com/orgs/foo/x',
        'https://github.com/orgs/bar',
        'https://github.com/other',
        'https://gist.github.com/a',
        'https://www.github.com/orgs/foo',
      ]
      for (const order of [all, [...all].reverse()]) {
        const specs = buildDnrRules(order, {}, NOW, PAGES)
        for (const url of urls) {
          expect(decide(specs, url), url).toBe(`gate:${resolveRuleForUrl(order, url)?.id}`)
        }
      }
    })
  })
})

describe('specificity', () => {
  it('带路径前缀的优先于不带的,路径更长的优先,路径相同时域名更长的优先', () => {
    expect(specificity(web('a.com', '/x'))).toBeGreaterThan(specificity(web('very-long-domain-name.example.com')))
    expect(specificity(web('a.com', '/x/y'))).toBeGreaterThan(specificity(web('a.com', '/x')))
    expect(specificity(web('sub.a.com', '/x'))).toBeGreaterThan(specificity(web('a.com', '/x')))
    expect(specificity(web('sub.a.com'))).toBeGreaterThan(specificity(web('a.com')))
  })
})
