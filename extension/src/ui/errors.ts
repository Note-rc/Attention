import type { OpFailure } from '@/engine/messages'
import { hasKey, t } from '@/i18n'

/** 把失败结果转成用户能看懂的提示 */
export function errorText(failure: OpFailure | { error: string; detail?: string }): string {
  const key = `err.${failure.error}`
  const base = hasKey(key) ? t(key) : t('err.unknown', { code: failure.error })
  if (!failure.detail) return base
  if (failure.error === 'target_conflict') return `${base}: ${failure.detail}`
  if (failure.error === 'target_invalid' || failure.error === 'target_duplicate') return `${base}: ${failure.detail}`
  return base
}
