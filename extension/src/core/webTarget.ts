import type { GuardRule, GuardTarget } from './types'

// 网站目标的规范化、匹配、优先级与重复检测。规范见 docs/spec/web-target.md。

export type NormalizeFailReason =
  | 'empty'
  | 'invalid'
  | 'unsupported_scheme'
  | 'ip_not_supported'
  | 'invalid_host'

/**
 * ok: 是否成功
 * host: 规范化后的域名
 * pathPrefix: 路径前缀(没有则为空)
 * reason: 失败原因
 */
export type NormalizeResult =
  | { ok: true; host: string; pathPrefix?: string }
  | { ok: false; reason: NormalizeFailReason }

const SCHEME_RE = /^[a-z][a-z0-9+.-]*:\/\//i
const IPV4_RE = /^\d{1,3}(\.\d{1,3}){3}$/

/** 把用户输入的网址或域名规范化为 { host, pathPrefix } */
export function normalizeWebInput(input: string): NormalizeResult {
  let text = input.trim()
  if (text === '') return { ok: false, reason: 'empty' }

  // 去掉开头的通配前缀(默认就匹配全部子域),可带协议
  text = text.replace(/^((?:[a-z][a-z0-9+.-]*:\/\/)?)\*\./i, '$1')
  if (!SCHEME_RE.test(text)) text = `https://${text}`

  let url: URL
  try {
    url = new URL(text)
  } catch {
    return { ok: false, reason: 'invalid' }
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') {
    return { ok: false, reason: 'unsupported_scheme' }
  }

  let host = url.hostname.toLowerCase().replace(/\.$/, '').replace(/^www\./, '')
  if (host.startsWith('[') || IPV4_RE.test(host)) return { ok: false, reason: 'ip_not_supported' }
  if (!host.includes('.')) return { ok: false, reason: 'invalid_host' }

  const path = url.pathname.replace(/\/+$/, '')
  const result: { ok: true; host: string; pathPrefix?: string } = { ok: true, host }
  if (path !== '') result.pathPrefix = path
  return result
}

/** 判断 URL 是否命中目标 */
export function matchUrl(urlText: string, target: Pick<GuardTarget, 'value' | 'pathPrefix'>): boolean {
  let url: URL
  try {
    url = new URL(urlText)
  } catch {
    return false
  }
  if (url.protocol !== 'http:' && url.protocol !== 'https:') return false
  const host = url.hostname.toLowerCase()
  if (host !== target.value && !host.endsWith(`.${target.value}`)) return false
  const prefix = target.pathPrefix
  if (!prefix) return true
  return url.pathname === prefix || url.pathname.startsWith(`${prefix}/`)
}

/**
 * 目标优先级,数值越大越具体:带路径前缀的优先于不带的,路径前缀更长的优先,路径相同时域名更长的优先。
 * 域名长度不超过 253,所以数值比较等价于依次比较(是否带路径、路径长度、域名长度),
 * 两个范围重叠的目标不可能得分相同(重叠意味着域名互为后缀、路径互为前缀,得分相同则就是同一个目标)。
 */
export function specificity(target: Pick<GuardTarget, 'value' | 'pathPrefix'>): number {
  const host = target.value.length
  return target.pathPrefix ? (1 + target.pathPrefix.length) * 1000 + host : host
}

/** 目标唯一键 */
export function targetKey(target: Pick<GuardTarget, 'kind' | 'value' | 'pathPrefix'>): string {
  return `${target.kind}|${target.value}|${target.pathPrefix ?? ''}`
}

/** 参与匹配的规则:启用且未删除 */
export function isActiveRule(rule: GuardRule): boolean {
  return rule.enabled && !rule.deleted
}

/** 一个 URL 应归属哪条规则(取优先级最高的 web 目标所属规则),没有则返回 null */
export function resolveRuleForUrl(rules: GuardRule[], urlText: string): GuardRule | null {
  let best: GuardRule | null = null
  let bestScore = -1
  for (const rule of rules) {
    if (!isActiveRule(rule)) continue
    for (const target of rule.targets) {
      if (target.kind !== 'web' || !matchUrl(urlText, target)) continue
      const score = specificity(target)
      if (score > bestScore) {
        best = rule
        bestScore = score
      }
    }
  }
  return best
}

/** 规则里命中该 URL 的目标(同时命中多个时取最具体的),没有则返回 null */
export function matchRuleTarget(rule: GuardRule, urlText: string): GuardTarget | null {
  let best: GuardTarget | null = null
  let bestScore = -1
  for (const target of rule.targets) {
    if (target.kind !== 'web' || !matchUrl(urlText, target)) continue
    const score = specificity(target)
    if (score > bestScore) {
      best = target
      bestScore = score
    }
  }
  return best
}

/** 候选目标已被哪条规则占用,没有则返回 null。已删除的规则不占用,被禁用的仍占用 */
export function findTargetOwner(
  rules: GuardRule[],
  candidate: Pick<GuardTarget, 'kind' | 'value' | 'pathPrefix'>,
  excludeRuleId?: string,
): GuardRule | null {
  const key = targetKey(candidate)
  for (const rule of rules) {
    if (rule.deleted || rule.id === excludeRuleId) continue
    if (rule.targets.some((t) => targetKey(t) === key)) return rule
  }
  return null
}

/** 把原始 URL 转成目标(用于“把当前网站加入受控”),失败返回 null */
export function targetFromUrl(urlText: string, now: number): GuardTarget | null {
  const result = normalizeWebInput(urlText)
  if (!result.ok) return null
  // 只取域名,不带路径前缀:一键加入的语义是整个网站
  return { kind: 'web', value: result.host, label: result.host, addedAt: now }
}

/** 转义 RE2 正则里的特殊字符 */
export function escapeRegex(text: string): string {
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')
}
