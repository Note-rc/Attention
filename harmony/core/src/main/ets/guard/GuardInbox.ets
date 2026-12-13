import { AppState, FsmEvent, Session } from '../core/Types'
import { isActiveRule } from '../core/Fsm'
import { STRATEGY_PREFIX, goalStrategyName, timeStrategyName, usageStrategyName } from './GuardPlan'

// 扩展(TimeGuardExtensionAbility)与主进程之间的 inbox 文件格式(纯逻辑)。
// 扩展是独立的轻量子进程,不能唤醒主进程,也不应改写 state.json:它只往 inbox 目录追加事件文件,
// 主进程在启动、回前台、收到 want 时读取并合并(单写者)。文件的读写由两侧各自完成,这里只定义格式。

/** inbox 文件所在的子目录名(位于 filesDir 下) */
export const INBOX_DIR: string = 'inbox'

/** 回调类型:start 策略生效,stop 策略失效,authOn 用户授予授权,authOff 用户撤销授权 */
export type InboxKind = 'start' | 'stop' | 'authOn' | 'authOff'

/**
 * kind: 回调类型
 * name: 策略名,授权类回调为空串
 * at: 回调发生的时间戳(毫秒)
 * note: 扩展侧附带的诊断信息(如通知是否发出、扩展看到的 filesDir),主进程不解释
 */
export interface InboxEntry {
  kind: InboxKind
  name: string
  at: number
  note: string
}

function isInboxKind(value: string): boolean {
  return value === 'start' || value === 'stop' || value === 'authOn' || value === 'authOff'
}

/**
 * 生成 inbox 文件名:按时间戳补零排序,同一毫秒内靠 nonce 区分
 * entry: 事件
 * nonce: 去重用的随机串,只允许字母和数字
 */
export function inboxFileName(entry: InboxEntry, nonce: string): string {
  let safe = ''
  for (let i = 0; i < nonce.length; i++) {
    const c = nonce.charCodeAt(i)
    const isDigit = c >= 48 && c <= 57
    const isUpper = c >= 65 && c <= 90
    const isLower = c >= 97 && c <= 122
    if (isDigit || isUpper || isLower) safe += nonce.charAt(i)
  }
  if (safe.length === 0) safe = 'x'
  return `${String(entry.at).padStart(13, '0')}_${entry.kind}_${safe.slice(0, 12)}.json`
}

/**
 * 把事件序列化成文件内容
 * entry: 事件
 */
export function serializeInboxEntry(entry: InboxEntry): string {
  return JSON.stringify(entry)
}

/**
 * 解析 inbox 文件内容;内容损坏或字段不合法时返回 undefined
 * text: 文件内容
 */
export function parseInboxEntry(text: string): InboxEntry | undefined {
  try {
    const raw = JSON.parse(text) as InboxEntry
    if (typeof raw.kind !== 'string' || !isInboxKind(raw.kind)) return undefined
    if (typeof raw.name !== 'string') return undefined
    if (typeof raw.at !== 'number' || !isFinite(raw.at)) return undefined
    return { kind: raw.kind, name: raw.name, at: raw.at, note: typeof raw.note === 'string' ? raw.note : '' }
  } catch (err) {
    return undefined
  }
}

/** 本应用策略名的种类:time 墙钟起止,goal 目标询问,usage 按使用量 */
export type StrategyTag = 'time' | 'goal' | 'usage'

/**
 * tag: 策略种类
 * idPart: 策略名里的会话 ID 部分(已去掉非字母数字字符并可能被截断)
 */
export interface ParsedStrategyName {
  tag: StrategyTag
  idPart: string
}

/**
 * 解析本应用的会话策略名 fg_t_ / fg_g_ / fg_u_ + 会话 ID;不是本应用的会话策略返回 undefined
 * name: 策略名
 */
export function parseStrategyName(name: string): ParsedStrategyName | undefined {
  if (!name.startsWith(STRATEGY_PREFIX)) return undefined
  const rest = name.slice(STRATEGY_PREFIX.length)
  if (rest.length < 3 || rest.charAt(1) !== '_') return undefined
  const letter = rest.charAt(0)
  let tag: StrategyTag
  if (letter === 't') tag = 'time'
  else if (letter === 'g') tag = 'goal'
  else if (letter === 'u') tag = 'usage'
  else return undefined
  const idPart = rest.slice(2)
  for (let i = 0; i < idPart.length; i++) {
    const c = idPart.charCodeAt(i)
    const isDigit = c >= 48 && c <= 57
    const isUpper = c >= 65 && c <= 90
    const isLower = c >= 97 && c <= 122
    if (!isDigit && !isUpper && !isLower) return undefined
  }
  return { tag: tag, idPart: idPart }
}

/** 策略生效时应提醒用户进入的页面:blocked 时间到了,checkIn 该确认目标进度 */
export type NoticeAction = 'blocked' | 'checkIn'

/**
 * 本应用会话策略生效时该提醒用户什么;不是会话策略返回 undefined(不提醒)
 * name: 策略名
 */
export function noticeActionOf(name: string): NoticeAction | undefined {
  const parsed = parseStrategyName(name)
  if (parsed === undefined) return undefined
  return parsed.tag === 'goal' ? 'checkIn' : 'blocked'
}

/**
 * 一个进行中会话可能对应的系统策略名:时间会话是墙钟或按使用量,目标会话只有一种
 * session: 会话
 */
export function sessionStrategyNames(session: Session): string[] {
  if (session.mode === 'time') return [timeStrategyName(session.id), usageStrategyName(session.id)]
  return [goalStrategyName(session.id)]
}

/**
 * ruleId: 命中的规则 ID
 * events: 应送入该规则状态机的事件
 */
export interface InboxRuleEvents {
  ruleId: string
  events: FsmEvent[]
}

/**
 * ruleEvents: 按回调时间顺序排列的规则事件
 * authChanged: 是否出现过授权开关回调,主进程应重新选择 Enforcer
 * ignored: 被忽略的事件数(非本应用策略、会话已结算、重复回调、stop 回调)
 */
export interface InboxResult {
  ruleEvents: InboxRuleEvents[]
  authChanged: boolean
  ignored: number
}

/**
 * 把扩展写下的 inbox 事件转成状态机事件(纯函数,不修改 state):
 * - start:会话策略生效,即时间会话到达截止时刻 / 额度用尽,或目标会话到达询问时刻 → 一条 usageDue,
 *   时刻取回调发生的时间而不是主进程处理的时间,状态机以 min(at, deadlineAt) 结算,延迟处理也不会多算时长。
 * - stop:只会由窗口结束或我们自己删除策略触发,不产生事件,计入 ignored。
 * - authOn / authOff:只标记 authChanged。
 * 幂等:只匹配规则里"进行中"的会话;会话已结算、目标会话已在等待回答、同一批里同名重复的回调都被忽略,
 * 所以 inbox 文件重复处理、或与 want 回流先后到达都不会重复结算。
 * state: 当前应用状态
 * entries: inbox 里读出的事件
 */
export function inboxToEvents(state: AppState, entries: InboxEntry[]): InboxResult {
  const sorted = entries.slice()
  sorted.sort((a: InboxEntry, b: InboxEntry) => a.at - b.at)
  const result: InboxResult = { ruleEvents: [], authChanged: false, ignored: 0 }
  const seen: string[] = []
  for (const entry of sorted) {
    if (entry.kind === 'authOn' || entry.kind === 'authOff') {
      result.authChanged = true
      continue
    }
    if (entry.kind !== 'start' || parseStrategyName(entry.name) === undefined || seen.indexOf(entry.name) >= 0) {
      result.ignored++
      continue
    }
    seen.push(entry.name)
    let matched = false
    for (const rule of state.rules) {
      if (!isActiveRule(rule)) continue
      const session = state.runtime[rule.id]?.session
      if (session === undefined || session.status !== 'active') continue
      if (sessionStrategyNames(session).indexOf(entry.name) < 0) continue
      if (session.mode === 'goal' && session.awaitingAnswerSince !== undefined) continue
      result.ruleEvents.push({ ruleId: rule.id, events: [{ type: 'usageDue', at: entry.at }] })
      matched = true
      break
    }
    if (!matched) result.ignored++
  }
  return result
}
