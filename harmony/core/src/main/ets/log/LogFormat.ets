import { MINUTE_MS } from '../core/Constants'
import { LogLevel } from './Logger'

// 日志的行格式与多文件合并(纯逻辑)。一行一条:
//   2026-12-18 14:05:09.123 I/engine[a3f9] 消息
// 时间是设备本地时间(毫秒);方括号里是进程实例号(每次进程启动随机生成,用来看出进程被杀重启)。

/** 行首时间戳的长度:yyyy-MM-dd HH:mm:ss.SSS */
const STAMP_LENGTH: number = 23
const STAMP_PATTERN: string = 'dddd-dd-dd dd:dd:dd.ddd'

function pad(n: number, width: number): string {
  return n.toString().padStart(width, '0')
}

/**
 * 按设备时区格式化成 yyyy-MM-dd HH:mm:ss.SSS
 * at: 毫秒时间戳
 * tzOffsetMin: 设备时区相对 UTC 的偏移分钟数,东区为正
 */
export function formatLogTimestamp(at: number, tzOffsetMin: number): string {
  const d = new Date(at + tzOffsetMin * MINUTE_MS)
  const date = `${pad(d.getUTCFullYear(), 4)}-${pad(d.getUTCMonth() + 1, 2)}-${pad(d.getUTCDate(), 2)}`
  const time = `${pad(d.getUTCHours(), 2)}:${pad(d.getUTCMinutes(), 2)}:${pad(d.getUTCSeconds(), 2)}`
  return `${date} ${time}.${pad(d.getUTCMilliseconds(), 3)}`
}

/**
 * 格式化成 HH:mm:ss,没有时间返回 "-"
 * at: 毫秒时间戳,可为空
 * tzOffsetMin: 设备时区偏移分钟数
 */
export function formatClockSec(at: number | undefined, tzOffsetMin: number): string {
  if (at === undefined) return '-'
  const d = new Date(at + tzOffsetMin * MINUTE_MS)
  return `${pad(d.getUTCHours(), 2)}:${pad(d.getUTCMinutes(), 2)}:${pad(d.getUTCSeconds(), 2)}`
}

/**
 * 把毫秒时长写成易读形式:45s / 4m12s / 1h02m;负数前加 "-"
 * ms: 毫秒时长
 */
export function formatDuration(ms: number): string {
  if (ms < 0) return '-' + formatDuration(-ms)
  const totalSec = Math.floor(ms / 1000)
  if (totalSec < 60) return `${totalSec}s`
  const totalMin = Math.floor(totalSec / 60)
  if (totalMin < 60) return `${totalMin}m${pad(totalSec % 60, 2)}s`
  return `${Math.floor(totalMin / 60)}h${pad(totalMin % 60, 2)}m`
}

/**
 * 把消息压成单行:换行换成可见的 " ⏎ ",保证一行一条、合并时不会错位
 * message: 原始消息
 */
export function singleLine(message: string): string {
  return message.split('\r').join('').split('\n').join(' ⏎ ')
}

/**
 * 组装一行日志(不含结尾换行)
 * at: 毫秒时间戳
 * tzOffsetMin: 设备时区偏移分钟数
 * level: 日志级别
 * tag: 模块标签
 * instance: 进程实例号
 * message: 消息
 */
export function formatLogLine(at: number, tzOffsetMin: number, level: LogLevel, tag: string, instance: string, message: string): string {
  return `${formatLogTimestamp(at, tzOffsetMin)} ${level}/${tag}[${instance}] ${singleLine(message)}`
}

/**
 * 一段文本按 UTF-8 编码占多少字节(轮转按字节算,中文占 3 字节)
 * text: 文本
 */
export function utf8Length(text: string): number {
  let bytes = 0
  for (let i = 0; i < text.length; i++) {
    const c = text.charCodeAt(i)
    if (c < 0x80) {
      bytes += 1
    } else if (c < 0x800) {
      bytes += 2
    } else if (c >= 0xd800 && c <= 0xdbff && i + 1 < text.length) {
      bytes += 4
      i++
    } else {
      bytes += 3
    }
  }
  return bytes
}

function isStampedLine(line: string): boolean {
  if (line.length <= STAMP_LENGTH || line.charAt(STAMP_LENGTH) !== ' ') return false
  for (let i = 0; i < STAMP_LENGTH; i++) {
    const expected = STAMP_PATTERN.charAt(i)
    const c = line.charCodeAt(i)
    if (expected === 'd') {
      if (c < 48 || c > 57) return false
    } else if (line.charAt(i) !== expected) {
      return false
    }
  }
  return true
}

/**
 * 一条日志:带时间戳的首行,加上它后面没有时间戳的续行
 * stamp: 首行时间戳,首行之前的游离行为空串
 * order: 在输入里出现的先后,时间戳相同时保持原顺序
 * lines: 首行与续行
 */
interface LogChunk {
  stamp: string
  order: number
  lines: string[]
}

/**
 * 把多个进程 / 多个文件的日志合并成一份按时间排序的文本。时间戳相同的行保持输入顺序;
 * 没有时间戳的行视为上一条的续行。
 * texts: 各文件的文本,传入顺序即同一时刻的先后顺序
 */
export function mergeLogTexts(texts: string[]): string {
  const chunks: LogChunk[] = []
  let order = 0
  for (const text of texts) {
    let current: LogChunk | undefined = undefined
    for (const raw of text.split('\n')) {
      const line = raw.endsWith('\r') ? raw.substring(0, raw.length - 1) : raw
      if (line.length === 0) continue
      if (isStampedLine(line)) {
        current = { stamp: line.substring(0, STAMP_LENGTH), order: order++, lines: [line] }
        chunks.push(current)
      } else if (current !== undefined) {
        current.lines.push(line)
      } else {
        current = { stamp: '', order: order++, lines: [line] }
        chunks.push(current)
      }
    }
  }
  chunks.sort((a: LogChunk, b: LogChunk): number => {
    if (a.stamp !== b.stamp) return a.stamp < b.stamp ? -1 : 1
    return a.order - b.order
  })
  const out: string[] = []
  for (const chunk of chunks) {
    for (const line of chunk.lines) out.push(line)
  }
  return out.length === 0 ? '' : out.join('\n') + '\n'
}
