import { Fragment, type ReactNode } from 'react'
import { t, type MsgKey } from '@/i18n'

/**
 * k: 文案键
 * p: 占位符的值
 */
interface TProps {
  k: MsgKey
  p?: Record<string, string | number>
}

/**
 * 渲染带 <b>…</b> 的文案。占位符的值始终按纯文本渲染(不会被当成标签),所以网址、规则名这类用户内容是安全的。
 */
export default function T({ k, p }: TProps) {
  const text = t(k, p)
  const parts: ReactNode[] = []
  const re = /<b>(.*?)<\/b>/gs
  let last = 0
  for (let m = re.exec(text); m; m = re.exec(text)) {
    if (m.index > last) parts.push(text.slice(last, m.index))
    parts.push(<b key={m.index}>{m[1]}</b>)
    last = m.index + m[0].length
  }
  if (last < text.length) parts.push(text.slice(last))
  return (
    <>
      {parts.map((part, i) => (
        <Fragment key={i}>{part}</Fragment>
      ))}
    </>
  )
}
