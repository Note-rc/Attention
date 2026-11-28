import type { GuardRule, RuleMode, Strictness } from '@/core/types'
import { formatMinutes } from './format'
import { t } from '@/i18n'

/** 守门方式的展示文字 */
export function modeLabel(mode: RuleMode): string {
  return t(`mode.${mode}`)
}

/** 绕过强度的展示文字 */
export function strictnessLabel(strictness: Strictness): string {
  return t(`strict.${strictness}`)
}

/** 绕过强度的说明 */
export function strictnessHint(strictness: Strictness): string {
  return t(`strictHint.${strictness}`)
}

/** 规则的一行摘要 */
export function ruleSummary(rule: GuardRule): string {
  const parts: string[] = []
  if (rule.mode !== 'goal') {
    parts.push(t('summary.durations', { list: rule.durationOptionsMin.map((m) => formatMinutes(m)).join(' / ') }))
    parts.push(
      rule.lockoutMin > 0 ? t('summary.lockout', { t: formatMinutes(rule.lockoutMin) }) : t('summary.noLockout'),
    )
  }
  if (rule.mode !== 'time') {
    parts.push(t('summary.interval', { t: formatMinutes(rule.checkInIntervalMin) }))
    parts.push(t('summary.escalate', { n: rule.maxNotDoneCount }))
  }
  parts.push(strictnessLabel(rule.strictness))
  return parts.join(' · ')
}
