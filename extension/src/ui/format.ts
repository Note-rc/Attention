import type { SessionStatus } from '@/core/types'
import { t } from '@/i18n'

const pad = (n: number) => String(n).padStart(2, '0')

/** 毫秒转 mm:ss 或 h:mm:ss,不足 0 按 0 处理,向上取整到秒 */
export function formatCountdown(ms: number): string {
  const total = Math.max(0, Math.ceil(ms / 1000))
  const h = Math.floor(total / 3600)
  const m = Math.floor((total % 3600) / 60)
  const s = total % 60
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`
}

/** 分钟数转可读文字,如 90 -> 1 小时 30 分钟 / 1 h 30 min */
export function formatMinutes(min: number): string {
  if (min < 60) return t('fmt.minutes', { n: min })
  const h = Math.floor(min / 60)
  const m = min % 60
  return m === 0 ? t('fmt.hours', { h }) : t('fmt.hoursMinutes', { h, m })
}

/** 秒数转可读文字 */
export function formatSeconds(sec: number): string {
  if (sec < 60) return t('fmt.seconds', { n: sec })
  return formatMinutes(Math.round(sec / 60))
}

/** 时间戳转 HH:mm */
export function formatClock(ts: number): string {
  const d = new Date(ts)
  return `${pad(d.getHours())}:${pad(d.getMinutes())}`
}

/** 时间戳转 MM-DD HH:mm */
export function formatDateTime(ts: number): string {
  const d = new Date(ts)
  return `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${formatClock(ts)}`
}

/** 会话状态的展示文字 */
export function statusLabel(status: SessionStatus): string {
  return t(`status.${status}`)
}

export const STATUS_BADGE: Record<SessionStatus, string> = {
  active: 'badge-primary',
  ended: 'badge-ok',
  expired: 'badge-warn',
}

/** 网址取主机和路径,用于简短展示 */
export function shortUrl(url: string): string {
  try {
    const u = new URL(url)
    const path = u.pathname === '/' ? '' : u.pathname
    return `${u.host}${path}`
  } catch {
    return url
  }
}
