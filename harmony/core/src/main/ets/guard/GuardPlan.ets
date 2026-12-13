import { AppState, GuardRule, RuleRuntime, Session } from '../core/Types'
import { MINUTE_MS } from '../core/Constants'
import { isActiveRule } from '../core/Fsm'

// 守护策略规划(纯逻辑,不依赖 Screen Time Guard Kit):把规则与运行态推导成“应该存在哪些系统限制 / 策略”,
// 并与系统里已有的策略做差,供 GuardKitEnforcer 增删。接口语义见 docs/platform/harmony.md。

/** 本应用写下的守护策略名前缀,清理历史策略时只处理带这个前缀的 */
export const STRATEGY_PREFIX: string = 'fg_'
/** 策略名最大长度(系统限制 1~64 个字符,仅字母、数字、下划线) */
export const STRATEGY_NAME_MAX: number = 64
/** 单个 AppInfo 最多容纳的 token 数(系统限制 100) */
export const MAX_APP_TOKENS: number = 100
/** 共享时长策略 totalDuration 的取值范围(分钟) */
export const MAX_DURATION_MIN: number = 1440

export type StrategyKind = 'inclusiveDuration' | 'startEnd' | 'totalDuration'
export type RestrictionKind = 'blocklist' | 'trustlist'

/**
 * name: 策略名,以 fg_ 开头,仅字母、数字、下划线
 * kind: 时间策略类型(共享时长 / 起止时间 / 总时长)
 * restriction: 限制类型;共享时长按文档必须为 trustlist,其余为 blocklist
 * tokens: 受管应用 token(去重)
 * totalDurationMin: 额度,仅共享时长与总时长使用,分钟
 * startTime: 起始时刻 HH:mm,仅起止时间策略使用
 * endTime: 结束时刻 HH:mm,仅起止时间策略使用;早于起始时刻表示次日
 */
export interface StrategyPlan {
  name: string
  kind: StrategyKind
  restriction: RestrictionKind
  tokens: string[]
  totalDurationMin?: number
  startTime?: string
  endTime?: string
}

/**
 * blockedTokens: 需要直接限制(黑名单)的 token 并集:空闲、锁定中、到期未结算或等待回答的规则
 * truncated: token 数超过系统上限被截断
 * strategies: 期望存在并已启动的守护策略
 */
export interface GuardPlan {
  blockedTokens: string[]
  truncated: boolean
  strategies: StrategyPlan[]
}

/**
 * remove: 需要先删除的策略名(已失效或定义有变化)
 * add: 需要新建的策略(新增或定义有变化)
 * keep: 定义没变的策略;仍需确认已启动
 */
export interface StrategyDiff {
  remove: string[]
  add: StrategyPlan[]
  keep: StrategyPlan[]
}

/** 时间控制会话的策略名 */
export function timeStrategyName(sessionId: string): string {
  return buildStrategyName('t', sessionId)
}

/** 目标会话的策略名 */
export function goalStrategyName(sessionId: string): string {
  return buildStrategyName('g', sessionId)
}

/** 按使用量计时的时间会话的策略名(共享时长策略,与墙钟起止策略的 fg_t_ 区分) */
export function usageStrategyName(sessionId: string): string {
  return buildStrategyName('u', sessionId)
}

function buildStrategyName(kindTag: string, sessionId: string): string {
  let id = ''
  for (let i = 0; i < sessionId.length; i++) {
    const c = sessionId.charCodeAt(i)
    const isDigit = c >= 48 && c <= 57
    const isUpper = c >= 65 && c <= 90
    const isLower = c >= 97 && c <= 122
    if (isDigit || isUpper || isLower) id += sessionId.charAt(i)
  }
  if (id.length === 0) id = 'x'
  const head = STRATEGY_PREFIX + kindTag + '_'
  return head + id.slice(0, STRATEGY_NAME_MAX - head.length)
}

/**
 * 按设备时区把时间戳格式化成 HH:mm
 * at: 毫秒时间戳
 * tzOffsetMin: 设备时区相对 UTC 的偏移分钟数
 */
export function formatClock(at: number, tzOffsetMin: number): string {
  const d = new Date(at + tzOffsetMin * MINUTE_MS)
  const h = d.getUTCHours()
  const m = d.getUTCMinutes()
  return (h < 10 ? '0' : '') + h + ':' + (m < 10 ? '0' : '') + m
}

/** 规则里所有鸿蒙 token(去重,保持顺序) */
export function harmonyTokensOf(rule: GuardRule): string[] {
  const out: string[] = []
  for (const tg of rule.targets) {
    if (tg.kind === 'harmony' && tg.value.length > 0 && out.indexOf(tg.value) < 0) out.push(tg.value)
  }
  return out
}

function addUnique(target: string[], tokens: string[]): void {
  for (const tk of tokens) {
    if (target.indexOf(tk) < 0) target.push(tk)
  }
}

function activeSessionOf(rt: RuleRuntime | undefined): Session | undefined {
  const s = rt?.session
  if (s === undefined || s.status !== 'active') return undefined
  return s
}

/**
 * 由规则与运行态规划系统限制:
 * - 空闲或锁定中:直接限制(setAppsRestriction 黑名单),用户打开受控应用会见到系统拦截页。
 * - 时间控制会话进行中:摘掉直接限制。按使用量计时的会话(usageQuotaMin)创建共享时长 + 许可清单策略;
 *   否则按持久化截止时刻创建黑名单起止策略(墙钟,旧系统与降级路径)。
 *   墙钟会话到期但尚未结算时按直接限制处理,等回到本应用由 usageDue / tick 结算。
 * - 目标会话进行中:摘掉直接限制,建起止时间策略,在 nextCheckInAt 的时刻开始强制打断,持续到次日同一时刻前一分钟,
 *   回答后由重新规划撤换;等待回答中直接限制。
 * state: 当前应用状态
 * now: 当前时间戳
 * tzOffsetMin: 设备时区偏移分钟数,用于起止时间策略的 HH:mm
 */
export function planGuard(state: AppState, now: number, tzOffsetMin: number): GuardPlan {
  const blocked: string[] = []
  const strategies: StrategyPlan[] = []

  for (const rule of state.rules) {
    if (!isActiveRule(rule)) continue
    const tokens = harmonyTokensOf(rule)
    if (tokens.length === 0) continue

    const rt = state.runtime[rule.id]
    const session = activeSessionOf(rt)
    if (session === undefined) {
      addUnique(blocked, tokens)
      continue
    }

    if (session.mode === 'time') {
      const remainingMs = (session.deadlineAt ?? now) - now
      if (remainingMs <= 0) {
        addUnique(blocked, tokens)
        continue
      }
      if (session.usageQuotaMin !== undefined) {
        // 按使用量计时:共享时长策略 + 许可清单(只含所选应用),系统只累计这些应用的前台使用,离开即暂停;
        // 额度用尽那一刻策略生效(扩展 onStart / 拦截页),此后只限制所选应用。额度固定,重新打开 App 不会重置。
        const quota = Math.min(Math.max(1, Math.floor(session.usageQuotaMin)), MAX_DURATION_MIN)
        strategies.push({
          name: usageStrategyName(session.id),
          kind: 'inclusiveDuration',
          restriction: 'trustlist',
          tokens,
          totalDurationMin: quota,
        })
        continue
      }
      // 系统策略只支持分钟。向上对齐,避免比界面倒计时提前拦截;
      // 使用固定截止时间,重新打开 App 不会重置额度,也不会把目标变成许可清单。
      const cutoff = Math.ceil((session.deadlineAt ?? now) / MINUTE_MS) * MINUTE_MS
      strategies.push({
        name: timeStrategyName(session.id),
        kind: 'startEnd',
        restriction: 'blocklist',
        tokens,
        startTime: formatClock(cutoff, tzOffsetMin),
        // 结束点置于会话开始之前,让“现在到截止”的放行窗口不落入跨日限制区间。
        endTime: formatClock(session.startedAt - MINUTE_MS, tzOffsetMin),
      })
      continue
    }

    if (session.awaitingAnswerSince !== undefined || session.nextCheckInAt === undefined) {
      addUnique(blocked, tokens)
      continue
    }
    strategies.push({
      name: goalStrategyName(session.id),
      kind: 'startEnd',
      restriction: 'blocklist',
      tokens,
      startTime: formatClock(session.nextCheckInAt, tzOffsetMin),
      endTime: formatClock(session.nextCheckInAt - (session.checkInIntervalMin ?? rule.checkInIntervalMin) * MINUTE_MS - MINUTE_MS, tzOffsetMin),
    })
  }

  const truncated = blocked.length > MAX_APP_TOKENS
  return {
    blockedTokens: truncated ? blocked.slice(0, MAX_APP_TOKENS) : blocked,
    truncated,
    strategies,
  }
}

function sameTokens(a: string[], b: string[]): boolean {
  if (a.length !== b.length) return false
  for (const tk of a) {
    if (b.indexOf(tk) < 0) return false
  }
  return true
}

/** 两个策略定义是否一致(token 顺序无关) */
export function sameStrategy(a: StrategyPlan, b: StrategyPlan): boolean {
  return (
    a.name === b.name &&
    a.kind === b.kind &&
    a.restriction === b.restriction &&
    a.totalDurationMin === b.totalDurationMin &&
    a.startTime === b.startTime &&
    a.endTime === b.endTime &&
    sameTokens(a.tokens, b.tokens)
  )
}

/**
 * 对比期望策略与系统里已有的策略:
 * - 带 fg_ 前缀但不在期望里的一律删除,防止触达 50 条上限(错误码 1019000004)
 * - 定义变化的先删后建,没变的保留
 * desired: planGuard 得到的期望策略
 * existing: 系统里查询到的策略(由绑定层转换成同样的结构)
 */
export function diffStrategies(desired: StrategyPlan[], existing: StrategyPlan[]): StrategyDiff {
  const remove: string[] = []
  const add: StrategyPlan[] = []
  const keep: StrategyPlan[] = []

  for (const ex of existing) {
    if (!ex.name.startsWith(STRATEGY_PREFIX)) continue
    let wanted = false
    for (const d of desired) {
      if (d.name === ex.name) {
        wanted = true
        break
      }
    }
    if (!wanted) remove.push(ex.name)
  }

  for (const d of desired) {
    let current: StrategyPlan | undefined = undefined
    for (const ex of existing) {
      if (ex.name === d.name) {
        current = ex
        break
      }
    }
    if (current === undefined) {
      add.push(d)
    } else if (sameStrategy(d, current)) {
      keep.push(d)
    } else {
      remove.push(d.name)
      add.push(d)
    }
  }
  return { remove, add, keep }
}
