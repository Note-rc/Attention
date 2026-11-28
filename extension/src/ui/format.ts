import type { SessionStatus } from '@/core/types'

const pad = (n: number) => String(n).padStart(2, '0')

/** 毫秒转 mm:ss 或 h:mm:ss,不足 0 按 0 处理,向上取整到秒 */
export function formatCountdown(ms: number): string {
  const total = Math.max(0, Math.ceil(ms / 1000))
  const h = Math.floor(total / 3600)
  const m = Math.floor((total % 3600) / 60)
  const s = total % 60
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`
}

/** 分钟数转中文,如 90 -> 1 小时 30 分钟 */
export function formatMinutes(min: number): string {
  if (min < 60) return `${min} 分钟`
  const h = Math.floor(min / 60)
  const m = min % 60
  return m === 0 ? `${h} 小时` : `${h} 小时 ${m} 分钟`
}

/** 秒数转中文 */
export function formatSeconds(sec: number): string {
  if (sec < 60) return `${sec} 秒`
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

export const STATUS_LABEL: Record<SessionStatus, string> = {
  active: '进行中',
  completed: '已完成',
  expired: '时间到',
  abandoned: '已放弃',
}

export const STATUS_BADGE: Record<SessionStatus, string> = {
  active: 'badge-primary',
  completed: 'badge-ok',
  expired: 'badge-warn',
  abandoned: 'badge-danger',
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
