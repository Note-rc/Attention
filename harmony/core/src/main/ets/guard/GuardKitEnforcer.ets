import { AppState } from '../core/Types'
import { Enforcer } from './Enforcer'
import { GuardBinding } from './GuardBinding'
import { GuardPlan, StrategyPlan, STRATEGY_PREFIX, diffStrategies, planGuard, harmonyTokensOf } from './GuardPlan'

// 基于 Screen Time Guard Kit 的 Enforcer。规划与操作排序是纯逻辑(planOperations,可在宿主机测试),
// 这里只负责查询系统现状、按顺序执行操作。需要守护 ACL 和用户授权。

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

export class GuardKitEnforcer implements Enforcer {
  private readonly binding: GuardBinding
  private readonly now: () => number
  private readonly tzOffsetMin: () => number
  private managedTokens: string[] = []

  /**
   * binding: 系统守护能力绑定
   * now: 当前时间戳来源
   * tzOffsetMin: 设备时区偏移分钟数来源,用于起止时间策略的 HH:mm
   */
  constructor(binding: GuardBinding, now: () => number, tzOffsetMin: () => number) {
    this.binding = binding
    this.now = now
    this.tzOffsetMin = tzOffsetMin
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
    for (const op of planOperations(plan, existing)) {
      await this.execute(op)
    }
  }

  async clear(): Promise<void> {
    const existing = await this.binding.queryStrategies()
    for (const s of existing) {
      if (s.name.startsWith(STRATEGY_PREFIX)) this.rememberTokens(s.tokens)
    }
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
