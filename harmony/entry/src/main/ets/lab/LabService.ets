import { GuardBinding, StrategyPlan, formatClock } from '@focusgate/core'
import { InboxItem, InboxStore } from '../store/InboxStore'

// 真机实验场(Lab 页)的后端:通过 GuardBinding 抽象创建 / 启动 / 停止 / 删除以 lab_ 开头的实验策略,
// 并读取扩展写入的 inbox。只用于摸清系统行为,与正式规则互不影响(策略名前缀不同,正式同步只清理 fg_ 前缀)。

/** 实验策略名前缀;扩展据此判断是否发实验通知 */
export const LAB_PREFIX: string = 'lab_'
const MINUTE_MS: number = 60000

function tzOffsetMin(): number {
  return -new Date().getTimezoneOffset()
}

/**
 * 实验场服务,界面通过它驱动 E1~E6 实验
 */
export class LabService {
  private readonly binding: GuardBinding
  private readonly inbox: InboxStore
  /** 实验使用的应用 token,由 pick 选出 */
  tokens: string[] = []

  /**
   * binding: 系统守护绑定
   * inbox: 主进程这一侧的 inbox
   */
  constructor(binding: GuardBinding, inbox: InboxStore) {
    this.binding = binding
    this.inbox = inbox
  }

  /** inbox 目录,用于和扩展写入的 note 里的目录对照(E1) */
  inboxPath(): string {
    return this.inbox.path()
  }

  /**
   * 打开系统应用选择页
   * context: UIAbility 上下文
   */
  async pick(context: Object): Promise<string> {
    this.tokens = await this.binding.pickApps(context, this.tokens)
    return `已选择 ${this.tokens.length} 个应用`
  }

  /**
   * 创建并启动一条起止时间策略(E1/E2/E3/E5):从 delayMin 分钟后开始,持续 lengthMin 分钟,限制所选应用。
   * delayMin: 开始前等待的分钟数,0 表示下一分钟起
   * lengthMin: 持续分钟数
   */
  async addWindow(delayMin: number, lengthMin: number, tag?: string): Promise<string> {
    this.requireTokens()
    const now = Date.now()
    const start = (Math.floor(now / MINUTE_MS) + 1 + delayMin) * MINUTE_MS
    const end = start + lengthMin * MINUTE_MS
    const plan: StrategyPlan = {
      name: `${LAB_PREFIX}se_${now % 1000000}${tag ?? ''}`,
      kind: 'startEnd',
      restriction: 'blocklist',
      tokens: this.tokens,
      startTime: formatClock(start, tzOffsetMin()),
      endTime: formatClock(end, tzOffsetMin()),
    }
    await this.binding.addStrategy(plan)
    await this.binding.startStrategy(plan.name)
    return `已创建并启动 ${plan.name}: ${plan.startTime} ~ ${plan.endTime}`
  }

  /**
   * 连续创建 count 条两分钟的起止窗口策略(起止同一分钟会被系统判为无效),依次在随后的每个整分钟生效,用来重复测量扩展回调与通知的可靠性
   * count: 策略条数
   */
  async addWindowBatch(count: number): Promise<string> {
    const lines: string[] = []
    for (let i = 0; i < count; i++) {
      lines.push(await this.addWindow(i, 1, `_${i}`))
    }
    return lines.join('; ')
  }

  /**
   * 创建并启动一条按使用量累计的策略(E4):许可清单 + INCLUSIVE_DURATION,额度分钟。
   * 许可清单语义未经验证,可能限制所选应用以外的应用;实验前须由用户确认,出问题用 removeAll 一键移除。
   * minutes: 额度分钟
   */
  async addUsage(minutes: number): Promise<string> {
    this.requireTokens()
    const plan: StrategyPlan = {
      name: `${LAB_PREFIX}in_${Date.now() % 1000000}`,
      kind: 'inclusiveDuration',
      restriction: 'trustlist',
      tokens: this.tokens,
      totalDurationMin: minutes,
    }
    await this.binding.addStrategy(plan)
    await this.binding.startStrategy(plan.name)
    return `已创建并启动 ${plan.name}: 额度 ${minutes} 分钟(许可清单)`
  }

  /** 列出系统里本应用的全部策略(实验的 lab_ 与正式会话的 fg_),排查正式策略是否真的建出来了 */
  async list(): Promise<string[]> {
    const plans = await this.binding.queryStrategies()
    const lines: string[] = []
    for (const p of plans) {
      const detail = p.kind === 'startEnd' ? `${p.startTime}~${p.endTime}` : `${p.totalDurationMin}分钟`
      lines.push(`${p.name} ${p.kind}/${p.restriction} ${detail} 应用${p.tokens.length}`)
    }
    return lines
  }

  /** 停止全部实验策略但保留定义(E5) */
  async stopAll(): Promise<string> {
    const names = await this.names()
    for (const name of names) {
      await this.binding.stopStrategy(name)
    }
    return `已停止 ${names.length} 条`
  }

  /** 删除全部实验策略(E5,也是 E4 出问题时的一键移除) */
  async removeAll(): Promise<string> {
    const names = await this.names()
    for (const name of names) {
      await this.binding.removeStrategy(name)
    }
    return `已删除 ${names.length} 条`
  }

  /** 读取 inbox 中全部事件,不删除 */
  peekInbox(): InboxItem[] {
    return this.inbox.readAll()
  }

  /** 清空 inbox */
  clearInbox(): void {
    this.inbox.clear()
  }

  private async names(): Promise<string[]> {
    const plans = await this.binding.queryStrategies()
    const names: string[] = []
    for (const p of plans) {
      if (p.name.startsWith(LAB_PREFIX)) names.push(p.name)
    }
    return names
  }

  private requireTokens(): void {
    if (this.tokens.length === 0) throw new Error('请先选择实验用的应用')
  }
}
