import type { GuardRule, RuleMode, Strictness } from '@/core/types'
import { formatMinutes, formatSeconds } from './format'

export const MODE_LABEL: Record<RuleMode, string> = {
  time: '时间控制',
  goal: '计划目标',
  ask: '每次询问',
}

export const STRICTNESS_LABEL: Record<Strictness, string> = {
  none: '不可绕过',
  friction: '摩擦解锁',
  relaxed: '宽松',
}

export const STRICTNESS_HINT: Record<Strictness, string> = {
  none: '锁定期内无法解锁',
  friction: '每天 1 次,需要等待并二次确认',
  relaxed: '每天 3 次,点一下即可',
}

/** 规则的一行摘要 */
export function ruleSummary(rule: GuardRule): string {
  const parts: string[] = []
  if (rule.mode !== 'goal') {
    parts.push(`时长 ${rule.durationOptionsMin.map((m) => formatMinutes(m)).join(' / ')}`)
    parts.push(rule.lockoutMin > 0 ? `超时锁定 ${formatMinutes(rule.lockoutMin)}` : '超时仅拦截当次')
  }
  if (rule.mode !== 'time') {
    parts.push(`询问间隔不超过 ${formatMinutes(rule.checkInIntervalMin)}`)
    parts.push(`连续 ${rule.maxNotDoneCount} 次“还没”升级提醒`)
  }
  parts.push(STRICTNESS_LABEL[rule.strictness])
  return parts.join(' · ')
}

/** 把待生效的补丁翻译成人话 */
export function describePatch(patch: Partial<GuardRule>): string[] {
  const out: string[] = []
  if (patch.deleted === true) out.push('删除这条规则')
  if (patch.enabled === false) out.push('停用这条规则')
  if (patch.mode !== undefined) out.push(`模式改为${MODE_LABEL[patch.mode]}`)
  if (patch.durationOptionsMin !== undefined) {
    out.push(`时长档位改为 ${patch.durationOptionsMin.map((m) => formatMinutes(m)).join(' / ')}`)
  }
  if (patch.lockoutMin !== undefined) {
    out.push(patch.lockoutMin > 0 ? `锁定时长改为 ${formatMinutes(patch.lockoutMin)}` : '取消超时锁定')
  }
  if (patch.checkInIntervalMin !== undefined) out.push(`询问间隔上限改为 ${formatMinutes(patch.checkInIntervalMin)}`)
  if (patch.graceLeaveSec !== undefined) out.push(`离开宽限改为 ${formatSeconds(patch.graceLeaveSec)}`)
  if (patch.maxNotDoneCount !== undefined) out.push(`升级提醒改为连续 ${patch.maxNotDoneCount} 次“还没”`)
  if (patch.strictness !== undefined) out.push(`绕过强度改为${STRICTNESS_LABEL[patch.strictness]}`)
  if (patch.targets !== undefined) out.push('移除部分网站')
  return out
}
