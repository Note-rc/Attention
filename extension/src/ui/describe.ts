import type { GuardRule } from '@/core/types'
import { formatMinutes } from './format'
import { t } from '@/i18n'

/** 规则的一行摘要 */
export function ruleSummary(rule: GuardRule): string {
  return [
    t('summary.interval', { t: formatMinutes(rule.checkInIntervalMin) }),
    t('summary.escalate', { n: rule.maxNotDoneCount }),
  ].join(' · ')
}
