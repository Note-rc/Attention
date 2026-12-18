import { AppState } from '../core/Types'
import { Enforcer } from './Enforcer'
import { GuardBinding } from './GuardBinding'
import { GuardPlan, StrategyPlan, STRATEGY_PREFIX, diffStrategies, planGuard, harmonyTokensOf } from './GuardPlan'
import { Logger, NOOP_LOGGER, logE, logI } from '../log/Logger'

// 基于 Screen Time Guard Kit 的 Enforcer。规划与操作排序是纯逻辑(planOperations,可在宿主机测试),
// 这里只负责查询系统现状、按顺序执行操作。需要守护 ACL 和用户授权。

const LOG_TAG: string = 'enforcer'

export type GuardOperationType = 'addStrategy' | 'removeStrategy' | 'startStrategy' | 'setBlockedApps'

/**
 * type: 操作类型
 * name: 策略名,removeStrategy / startStrategy 使用
 * strategy: 策略定义,addStrategy 使用
 * tokens: 直接限制的 token,setBlockedApps 使用
 */
export interface GuardOperation {
  type: GuardOperationType
  name?: string
  strategy?: StrategyPlan
  tokens?: string[]
}

/**
 * 把期望状态相对系统现状的差异排成有序操作,尽量不留“既没有策略也没有限制”的空档:
 * 1. 删除定义有变化的旧策略(同名策略不能重复添加,这一步有短暂空档,不可避免)
 * 2. 添加新增和变化的策略
 * 3. 启动全部期望策略(未变化的也确认一次,上次可能在添加后、启动前中断;已在运行视为成功)
 * 4. 设置需要的直接限制并显式解除已撤销的限制,先于清理旧策略
 * 5. 删除不再需要的历史策略,防止触达 50 条上限
 * plan: planGuard 得到的期望状态
 * existing: 系统里已有的策略
 */
export function planOperations(plan: GuardPlan, existing: StrategyPlan[]): GuardOperation[] {
  const diff = diffStrategies(plan.strategies, existing)
  const ops: GuardOperation[] = []

  const replaced: string[] = []
  for (const s of diff.add) {
    if (diff.remove.indexOf(s.name) >= 0) replaced.push(s.name)
  }
  for (const name of replaced) ops.push({ type: 'removeStrategy', name })
  for (const s of diff.add) ops.push({ type: 'addStrategy', strategy: s })
  for (const s of diff.keep) ops.push({ type: 'startStrategy', name: s.name })
  for (const s of diff.add) ops.push({ type: 'startStrategy', name: s.name })
  ops.push({ type: 'setBlockedApps', tokens: plan.blockedTokens })
  for (const name of diff.remove) {
    if (replaced.indexOf(name) < 0) ops.push({ type: 'removeStrategy', name })
  }
  return ops
}

/**
 * 一个策略的日志描述:名称 + 类型 + 起止时刻 / 额度 + 限制类型 + token 数(不写 token 本身)
 * s: 策略定义
 */
export function describeStrategy(s: StrategyPlan): string {
  let window = ''
  if (s.startTime !== undefined && s.endTime !== undefined) window = ` ${s.startTime}~${s.endTime}`
  if (s.totalDurationMin !== undefined) window += ` ${s.totalDurationMin}m`
  return `${s.name}[${s.kind}${window} ${s.restriction} tokens=${s.tokens.length}]`
}

/**
 * 一个操作的日志描述,如 addStrategy(fg_g_ab12[startEnd 14:20~14:09 blocklist tokens=2])、setBlockedApps(n=3)
 * op: 要执行的操作
 */
export function describeOperation(op: GuardOperation): string {
  if (op.type === 'addStrategy' && op.strategy !== undefined) return `addStrategy(${describeStrategy(op.strategy)})`
  if (op.type === 'setBlockedApps') return `setBlockedApps(n=${op.tokens === undefined ? 0 : op.tokens.length})`
  return `${op.type}(${op.name === undefined ? '' : op.name})`
}

function strategyNames(list: StrategyPlan[]): string {
  if (list.length === 0) return '-'
  return list.map((s: StrategyPlan): string => s.name).join(',')
}

export class GuardKitEnforcer implements Enforcer {
  private readonly binding: GuardBinding
  private readonly now: () => number
  private readonly tzOffsetMin: () => number
  private readonly log: Logger
  private managedTokens: string[] = []

  /**
   * binding: 系统守护能力绑定
   * now: 当前时间戳来源
   * tzOffsetMin: 设备时区偏移分钟数来源,用于起止时间策略的 HH:mm
   * log: 诊断日志,默认不记录
   */
  constructor(binding: GuardBinding, now: () => number, tzOffsetMin: () => number, log: Logger = NOOP_LOGGER) {
    this.binding = binding
    this.now = now
    this.tzOffsetMin = tzOffsetMin
    this.log = log
  }

  async isAvailable(): Promise<boolean> {
    if (!(await this.binding.isSupported())) return false
    return (await this.binding.authState()) === 'granted'
  }

  async sync(state: AppState): Promise<void> {
    const plan = planGuard(state, this.now(), this.tzOffsetMin())
    const existing = await this.binding.queryStrategies()
    // 包括已暂停、删除及本进程内换掉的目标,确保停止/删除能解除直接限制。
    for (const rule of state.rules) this.rememberTokens(harmonyTokensOf(rule))
    for (const strategy of existing) {
      if (strategy.name.startsWith(STRATEGY_PREFIX)) this.rememberTokens(strategy.tokens)
    }
    const ops = planOperations(plan, existing)
    const begin = this.now()
    logI(this.log, LOG_TAG, `sync 期望 blocked=${plan.blockedTokens.length}${plan.truncated ? '(已截断)' : ''} strategies=${strategyNames(plan.strategies)}`
      + ` | 系统现有=${strategyNames(existing)} | ops=${ops.map((op: GuardOperation): string => describeOperation(op)).join(' ')}`)
    for (const op of ops) {
      try {
        await this.execute(op)
      } catch (err) {
        logE(this.log, LOG_TAG, `sync 失败 op=${describeOperation(op)}`)
        // ArkTS 只允许抛 Error 类型;原样交给上层(AppController)带着错误码记日志
        throw err as Error
      }
    }
    logI(this.log, LOG_TAG, `sync 完成 ops=${ops.length} +${this.now() - begin}ms`)
  }

  async clear(): Promise<void> {
    const existing = await this.binding.queryStrategies()
    for (const s of existing) {
      if (s.name.startsWith(STRATEGY_PREFIX)) this.rememberTokens(s.tokens)
    }
    logI(this.log, LOG_TAG, `clear 解除全部限制 tokens=${this.managedTokens.length} strategies=${strategyNames(existing)}`)
    await this.binding.setBlockedApps([], this.managedTokens)
    for (const s of existing) {
      if (s.name.startsWith(STRATEGY_PREFIX)) await this.binding.removeStrategy(s.name)
    }
  }

  private async execute(op: GuardOperation): Promise<void> {
    if (op.type === 'addStrategy' && op.strategy !== undefined) {
      await this.binding.addStrategy(op.strategy)
    } else if (op.type === 'removeStrategy' && op.name !== undefined) {
      await this.binding.removeStrategy(op.name)
    } else if (op.type === 'startStrategy' && op.name !== undefined) {
      await this.binding.startStrategy(op.name)
    } else if (op.type === 'setBlockedApps' && op.tokens !== undefined) {
      await this.binding.setBlockedApps(op.tokens, this.managedTokens)
    }
  }

  private rememberTokens(tokens: string[]): void {
    for (const token of tokens) {
      if (this.managedTokens.indexOf(token) < 0) this.managedTokens.push(token)
    }
  }
}
