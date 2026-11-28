import { escapeRegex, isActiveRule, specificity } from '@/core/webTarget'
import type { GuardRule, GuardTarget, RuleRuntime } from '@/core/types'
import type { DnrRuleSpec } from './types'

// 把规则和运行态映射成 declarativeNetRequest 动态规则。规范见 docs/spec/web-target.md。

/** 用到的页面地址,不带查询串 */
export interface DnrPages {
  gate: string
  blocked: string
}

export function regexFor(target: Pick<GuardTarget, 'pathPrefix'>): string {
  if (!target.pathPrefix) return '^https?://.*'
  return `^https?://[^/?#]*${escapeRegex(target.pathPrefix)}([/?#].*)?$`
}

/**
 * 按规则状态生成动态规则:
 * - 已锁定: 重定向到 blocked 页
 * - 有进行中会话: 放行
 * - 其他: 重定向到 gate 页
 *
 * 三种动作的优先级都是 1 + specificity,同一个地址只由最具体的目标所属规则决定。
 * 放行不能抬高优先级:否则范围更大的规则有会话时,会把范围更小的规则(如 youtube.com 与 youtube.com/shorts)的守门和锁定一并放过。
 */
export function buildDnrRules(
  rules: GuardRule[],
  runtime: Record<string, RuleRuntime>,
  now: number,
  pages: DnrPages,
): DnrRuleSpec[] {
  const out: DnrRuleSpec[] = []
  let id = 1
  for (const rule of rules) {
    if (!isActiveRule(rule)) continue
    const rt = runtime[rule.id]
    const locked = rt?.lockedUntil !== undefined && rt.lockedUntil > now
    const active = rt?.session?.status === 'active'
    for (const target of rule.targets) {
      if (target.kind !== 'web') continue
      const spec = specificity(target)
      const condition: DnrRuleSpec['condition'] = {
        requestDomains: [target.value],
        regexFilter: regexFor(target),
        resourceTypes: ['main_frame'],
      }
      if (locked) {
        out.push({
          id: id++,
          priority: 1 + spec,
          action: { type: 'redirect', redirect: { regexSubstitution: `${pages.blocked}?rule=${rule.id}&url=\\0` } },
          condition,
        })
      } else if (active) {
        out.push({ id: id++, priority: 1 + spec, action: { type: 'allow' }, condition })
      } else {
        out.push({
          id: id++,
          priority: 1 + spec,
          action: { type: 'redirect', redirect: { regexSubstitution: `${pages.gate}?rule=${rule.id}&url=\\0` } },
          condition,
        })
      }
    }
  }
  return out
}
