import { Want } from '@kit.AbilityKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { util } from '@kit.ArkTS'
import {
  AppState,
  Enforcer,
  FsmEffect,
  FsmEvent,
  GuardBinding,
  GuardKitEnforcer,
  GuardRule,
  GuardTarget,
  GuardWantParams,
  RuleRuntime,
  RuntimePhase,
  SoftEnforcer,
  createDefaultRule,
  createDefaultSettings,
  harmonyTokensOf,
  nextWakeAt,
  phaseOf,
  resolveGuardWant,
  step,
} from '@focusgate/core'
import { createGuardBinding } from '../enforcer/GuardBindingFactory'
import { StateStore } from '../store/StateStore'

const DOMAIN: number = 0x0001
const TAG: string = 'FocusGate'

/** 设备时区相对 UTC 的偏移分钟数,东区为正 */
function tzOffsetMin(): number {
  return -new Date().getTimezoneOffset()
}

/**
 * 从系统拦截页拉起本应用的 want 里取出参数。参数名 token / strategyNames 来自官方文档的描述,
 * 实机上是否原样如此需要验证,所以收到时会把原始参数打印到日志。
 */
function readWantParams(want: Want): GuardWantParams {
  const params: GuardWantParams = { strategyNames: [] }
  const raw = want.parameters
  if (raw === undefined) return params
  hilog.info(DOMAIN, TAG, 'want parameters: %{public}s', JSON.stringify(raw))
  const token = raw['token']
  if (typeof token === 'string') params.token = token
  const names = raw['strategyNames']
  if (Array.isArray(names)) {
    for (const name of names as Object[]) {
      if (typeof name === 'string') params.strategyNames.push(name)
    }
  }
  return params
}

/**
 * 应用控制器:持有状态,把事件送入状态机,持久化,并通知 Enforcer 同步系统限制。
 * 所有改动串行执行,避免界面事件、定时唤醒和 want 回流交叉写状态。
 */
export class AppController {
  private static instance: AppController | undefined = undefined

  private readonly store: StateStore
  private state: AppState
  private enforcer: Enforcer = new SoftEnforcer()
  private binding: GuardBinding | undefined = undefined
  private chain: Promise<void> = Promise.resolve()
  /** 当前使用的 Enforcer 类型:soft 或 guardKit */
  enforcerKind: string = 'soft'
  /** 最近一次同步系统限制失败的原因,空串表示正常 */
  lastError: string = ''

  private constructor(store: StateStore, state: AppState) {
    this.store = store
    this.state = state
  }

  /**
   * 初始化单例:读取本地状态(没有则创建),并选择 Enforcer
   * filesDir: 沙箱目录
   */
  static async init(filesDir: string): Promise<AppController> {
    if (AppController.instance !== undefined) return AppController.instance
    const store = new StateStore(filesDir)
    let state = store.load()
    if (state === undefined) {
      const deviceId = util.generateRandomUUID()
      const empty: Record<string, RuleRuntime> = {}
      state = {
        rules: [],
        runtime: empty,
        sessions: [],
        settings: createDefaultSettings(deviceId, Date.now()),
        deviceId: deviceId,
      }
    }
    const controller = new AppController(store, state)
    AppController.instance = controller
    await controller.refreshEnforcer()
    return controller
  }

  static get(): AppController | undefined {
    return AppController.instance
  }

  getState(): AppState {
    return this.state
  }

  /**
   * 重新选择 Enforcer:有真实绑定、设备支持且用户已授权时用 GuardKitEnforcer,否则退回 SoftEnforcer。
   * 授权状态变化后需要再调一次。
   */
  async refreshEnforcer(): Promise<void> {
    this.binding = createGuardBinding()
    this.enforcer = new SoftEnforcer()
    this.enforcerKind = 'soft'
    const binding = this.binding
    if (binding === undefined) return
    try {
      const guard = new GuardKitEnforcer(binding, () => Date.now(), () => tzOffsetMin())
      if (await guard.isAvailable()) {
        this.enforcer = guard
        this.enforcerKind = 'guardKit'
      }
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'probe guard kit failed: %{public}s', JSON.stringify(err))
    }
    await this.enqueue(async () => {
      await this.syncEnforcer()
    })
  }

  /**
   * 系统守护能力是否存在(guard 产物)且尚未授权,界面据此显示授权入口
   */
  async needsAuthorization(): Promise<boolean> {
    const binding = this.binding
    if (binding === undefined) return false
    try {
      if (!(await binding.isSupported())) return false
      return (await binding.authState()) !== 'granted'
    } catch (err) {
      return false
    }
  }

  /**
   * context: UIAbility 上下文
   */
  async requestAuthorization(context: Object): Promise<void> {
    const binding = this.binding
    if (binding === undefined) return
    try {
      await binding.requestAuth(context)
      this.lastError = ''
    } catch (err) {
      this.lastError = JSON.stringify(err)
    }
    await this.refreshEnforcer()
  }

  /**
   * 创建一条默认规则
   */
  addRule(): Promise<void> {
    return this.enqueue(async () => {
      const now = Date.now()
      const name = `规则 ${this.state.rules.length + 1}`
      this.state.rules.push(createDefaultRule(util.generateRandomUUID(), this.state.deviceId, now, name))
      this.persist()
    })
  }

  /**
   * 打开系统应用选择页,把选择结果写入规则的 harmony 目标(保留 web / android 等其他目标)
   * ruleId: 规则 ID
   * context: UIAbility 上下文
   */
  async pickApps(ruleId: string, context: Object): Promise<void> {
    const binding = this.binding
    const rule = this.findRule(ruleId)
    if (binding === undefined || rule === undefined) return
    try {
      const tokens = await binding.pickApps(context, harmonyTokensOf(rule))
      this.lastError = ''
      await this.enqueue(async () => {
        this.replaceHarmonyTargets(ruleId, tokens)
        this.persist()
        await this.syncEnforcer()
      })
    } catch (err) {
      this.lastError = JSON.stringify(err)
    }
  }

  /**
   * 对规则按默认时长开始一次时间会话
   */
  startTime(ruleId: string): Promise<FsmEffect[]> {
    const rule = this.findRule(ruleId)
    const minutes = rule === undefined ? 15 : rule.defaultDurationMin
    return this.dispatch(ruleId, {
      type: 'startTime',
      at: Date.now(),
      sessionId: util.generateRandomUUID(),
      durationMin: minutes,
    })
  }

  /**
   * 把事件送入状态机并持久化、同步系统限制
   * ruleId: 规则 ID
   * event: 状态机事件
   */
  dispatch(ruleId: string, event: FsmEvent): Promise<FsmEffect[]> {
    let effects: FsmEffect[] = []
    return this.enqueue(async () => {
      effects = this.applyEvent(ruleId, event)
      this.persist()
      await this.syncEnforcer()
    }).then(() => effects)
  }

  /**
   * 处理从系统拦截页拉起本应用的 want:按 resolveGuardWant 得到的事件顺序送入状态机
   */
  handleWant(want: Want): Promise<void> {
    return this.enqueue(async () => {
      const resolution = resolveGuardWant(this.state, readWantParams(want), Date.now())
      const ruleId = resolution.ruleId
      if (ruleId === undefined) return
      for (const event of resolution.events) {
        this.applyEvent(ruleId, event)
      }
      this.persist()
      await this.syncEnforcer()
    })
  }

  /**
   * 前台时调用:到期的规则补送 tick,让状态机结算
   */
  settleDue(): Promise<void> {
    return this.enqueue(async () => {
      const now = Date.now()
      let changed = false
      for (const rule of this.state.rules) {
        const runtime = this.state.runtime[rule.id]
        if (runtime === undefined) continue
        const wake = nextWakeAt(runtime, rule)
        if (wake !== null && wake <= now) {
          this.applyEvent(rule.id, { type: 'tick', at: now })
          changed = true
        }
      }
      if (changed) {
        this.persist()
        await this.syncEnforcer()
      }
    })
  }

  /**
   * 规则当前所处阶段,界面展示用
   */
  phaseOfRule(ruleId: string): RuntimePhase {
    const runtime = this.state.runtime[ruleId]
    if (runtime === undefined) return 'idle'
    return phaseOf(runtime, Date.now())
  }

  private findRule(ruleId: string): GuardRule | undefined {
    for (const rule of this.state.rules) {
      if (rule.id === ruleId) return rule
    }
    return undefined
  }

  private replaceHarmonyTargets(ruleId: string, tokens: string[]): void {
    const rule = this.findRule(ruleId)
    if (rule === undefined) return
    const now = Date.now()
    const targets: GuardTarget[] = []
    for (const t of rule.targets) {
      if (t.kind !== 'harmony') targets.push(t)
    }
    for (const token of tokens) {
      targets.push({ kind: 'harmony', value: token, addedAt: now })
    }
    rule.targets = targets
    rule.updatedAt = now
    rule.deviceId = this.state.deviceId
  }

  private applyEvent(ruleId: string, event: FsmEvent): FsmEffect[] {
    const rule = this.findRule(ruleId)
    if (rule === undefined) return []
    const empty: RuleRuntime = { ruleId: ruleId }
    const runtime = this.state.runtime[ruleId] ?? empty
    const result = step(runtime, rule, event, { deviceId: this.state.deviceId, tzOffsetMin: tzOffsetMin() })
    this.state.runtime[ruleId] = result.runtime
    for (const effect of result.effects) {
      if (effect.type === 'sessionEnded' && effect.session !== undefined) {
        this.state.sessions.push(effect.session)
      }
    }
    return result.effects
  }

  private persist(): void {
    try {
      this.store.save(this.state)
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'persist state failed: %{public}s', JSON.stringify(err))
    }
  }

  private async syncEnforcer(): Promise<void> {
    try {
      await this.enforcer.sync(this.state)
      this.lastError = ''
    } catch (err) {
      this.lastError = JSON.stringify(err)
      hilog.error(DOMAIN, TAG, 'sync enforcer failed: %{public}s', this.lastError)
    }
  }

  private enqueue(task: () => Promise<void>): Promise<void> {
    const run = this.chain.then(() => task())
    this.chain = run.then(
      () => {},
      () => {},
    )
    return run
  }
}
