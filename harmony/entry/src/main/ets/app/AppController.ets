import { Want } from '@kit.AbilityKit'
import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import {
  AppState,
  CheckInAnswer,
  Enforcer,
  FinishAnswer,
  FsmEffect,
  FsmEvent,
  GateInfo,
  GuardBinding,
  GuardKitEnforcer,
  GuardRule,
  GuardWantParams,
  Logger,
  RouteTarget,
  RuleRuntime,
  RuntimePhase,
  Session,
  SoftEnforcer,
  copyRule,
  createDefaultRule,
  createDefaultSettings,
  describeEffects,
  describeEvent,
  describePhase,
  describeSession,
  endReasonOf,
  formatDuration,
  gateInfoOf,
  harmonyTokensOf,
  inboxToEvents,
  logE,
  logI,
  logW,
  nextWakeAt,
  phaseOf,
  resolveGuardWant,
  routeAfterOpen,
  routeFromNotice,
  ruleLabel,
  shortId,
  step,
  stopRule,
  deleteRule,
  secondsToNextCheckIn,
  validateRuleDraft,
} from '@focusgate/core'
import { createGuardBinding } from 'entry/ets/enforcer/GuardBindingFactory'
import { StateStore } from '../store/StateStore'
import { InboxItem, InboxStore } from '../store/InboxStore'
import { LAB_PREFIX, LabService } from '../lab/LabService'
import { NotifyAction, WANT_PARAM_ACTION, WANT_PARAM_STRATEGY } from '../notify/Notifier'

const LOG_TAG: string = 'app'

/** 用户在系统授权页或应用选择页主动取消(guardService.ErrorCode.USER_CANCELED) */
const ERR_USER_CANCELED: number = 1019000003

function errorText(err: Error): string {
  const code = (err as BusinessError).code
  return `${code === undefined ? '' : code + ': '}${err.message || JSON.stringify(err)}`
}

/**
 * 用户主动取消不是故障:不应提示"同步异常",也不应把规则标成同步失败
 * err: 系统弹窗(授权 / 选应用)抛出的错误
 */
function isUserCanceled(err: Error): boolean {
  return (err as BusinessError).code === ERR_USER_CANCELED
}

/** 设备时区相对 UTC 的偏移分钟数,东区为正 */
function tzOffsetMin(): number {
  return -new Date().getTimezoneOffset()
}

/**
 * want 参数的日志文字:逐项列出参数名与值,但 token(被管控应用的标识)只留前 6 位和长度
 * raw: want.parameters
 */
function describeWantParams(raw: Record<string, Object>): string {
  const parts: string[] = []
  for (const key of Object.keys(raw)) {
    const value = raw[key]
    if (key === 'token' && typeof value === 'string') {
      parts.push(`token=${shortId(value)}…(${value.length}字符)`)
    } else {
      parts.push(`${key}=${JSON.stringify(value)}`)
    }
  }
  return parts.join(' ')
}

/**
 * 从系统拦截页拉起本应用的 want 里取出参数。参数名 token / strategyNames 来自官方文档的描述,
 * 实机上是否原样如此需要验证,所以收到时会把参数打印到日志(token 脱敏)。
 * want: 拉起本应用的 want
 * log: 诊断日志
 */
function readWantParams(want: Want, log: Logger): GuardWantParams {
  const params: GuardWantParams = { strategyNames: [] }
  const raw = want.parameters
  if (raw === undefined) {
    logI(log, LOG_TAG, 'want 没有 parameters')
    return params
  }
  logI(log, LOG_TAG, `want parameters: ${describeWantParams(raw)}`)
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
 * 从通知点击拉起本应用的 want 里取出提示参数:动作与触发通知的策略名;不是通知拉起则返回 undefined
 * want: 拉起本应用的 want
 */
function readNoticeHint(want: Want): NoticeHint | undefined {
  const raw = want.parameters
  if (raw === undefined) return undefined
  const action = raw[WANT_PARAM_ACTION]
  if (action !== 'checkIn') return undefined
  const strategy = raw[WANT_PARAM_STRATEGY]
  return { action: action as NotifyAction, strategy: typeof strategy === 'string' ? strategy : '' }
}

/**
 * action: 通知想让用户进入的页面
 * strategy: 触发通知的守护策略名,可能为空串
 */
export interface NoticeHint {
  action: NotifyAction
  strategy: string
}

/**
 * ok: 命令是否已执行
 * reason: 失败原因:状态机的拒绝原因(session_active / goal_too_short ...)或本层错误(no_rule / need_app);成功为空串
 * effects: 状态机产生的效果
 */
export interface CommandResult {
  ok: boolean
  reason: string
  effects: FsmEffect[]
}

/**
 * ok: 是否已保存
 * error: 校验错误码(见 core 的 ValidationError),成功为空串
 * detail: 错误细节,冲突时为占用目标的规则名称
 * ruleId: 规则 ID
 */
export interface SaveRuleResult {
  ok: boolean
  error: string
  detail: string
  ruleId: string
}

/**
 * target: 要打开的页面
 * fromSystem: 是否由系统拦截页 / 通知拉起(完成后应用退回去,而不是留在规则列表)
 */
export interface PendingRoute {
  target: RouteTarget
  fromSystem: boolean
}

function commandFailed(reason: string): CommandResult {
  return { ok: false, reason: reason, effects: [] }
}

/** 界面订阅的存储键:状态修订号与待处理路由序号,变化时界面重新读取 */
export const STORAGE_REV: string = 'fgRev'
export const STORAGE_ROUTE_SEQ: string = 'fgRouteSeq'

/**
 * 应用控制器:持有状态,把事件送入状态机,持久化,并通知 Enforcer 同步系统限制。
 * 所有改动串行执行,避免界面事件、定时唤醒和 want 回流交叉写状态。
 */
export class AppController {
  private static instance: AppController | undefined = undefined

  private readonly store: StateStore
  private readonly inbox: InboxStore
  private readonly log: Logger
  private state: AppState
  private enforcer: Enforcer = new SoftEnforcer()
  private binding: GuardBinding | undefined = undefined
  private chain: Promise<void> = Promise.resolve()
  /** 当前使用的 Enforcer 类型:soft 或 guardKit */
  enforcerKind: string = 'soft'
  /** 最近一次同步系统限制失败的原因,空串表示正常 */
  lastError: string = ''
  /** 最近一次被拉起的 want 参数(原始 JSON),实验场与排查用 */
  lastWant: string = ''
  private lab: LabService | undefined = undefined
  /** 系统守护能力存在但尚未授权,在刷新 Enforcer 时更新,界面同步读取 */
  private authNeeded: boolean = false
  private rev: number = 0
  private routeSeq: number = 0
  private pendingRoute: PendingRoute | undefined = undefined

  private constructor(store: StateStore, inbox: InboxStore, state: AppState, log: Logger) {
    this.store = store
    this.inbox = inbox
    this.state = state
    this.log = log
  }

  /**
   * 初始化单例:读取本地状态(没有则创建),并选择 Enforcer
   * filesDir: 沙箱目录
   * log: 诊断日志
   */
  static async init(filesDir: string, log: Logger): Promise<AppController> {
    if (AppController.instance !== undefined) return AppController.instance
    const store = new StateStore(filesDir, log)
    let state = store.load()
    const loaded = state !== undefined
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
    const controller = new AppController(store, new InboxStore(filesDir, log), state, log)
    AppController.instance = controller
    logI(log, LOG_TAG, `初始化 state=${loaded ? 'loaded' : 'new'} dev=${shortId(state.deviceId)} ${controller.stateBrief(Date.now())}`)
    await controller.refreshEnforcer()
    controller.syncNotifyFlag()
    // 应用被杀期间扩展写下的事件,启动时先合并,界面看到的就是已结算后的状态
    await controller.drainInbox()
    return controller
  }

  static get(): AppController | undefined {
    return AppController.instance
  }

  getState(): AppState {
    return this.state
  }

  /** 真机实验场:只有 guard 产物才有系统守护绑定,soft 下为 undefined,界面据此隐藏入口 */
  labService(): LabService | undefined {
    return this.lab
  }

  /**
   * 重新选择 Enforcer:有真实绑定、设备支持且用户已授权时用 GuardKitEnforcer,否则退回 SoftEnforcer。
   * 授权状态变化后需要再调一次。
   */
  async refreshEnforcer(): Promise<void> {
    this.binding = createGuardBinding()
    this.lab = this.binding === undefined ? undefined : (this.lab ?? new LabService(this.binding, this.inbox))
    this.enforcer = new SoftEnforcer()
    this.enforcerKind = 'soft'
    this.authNeeded = false
    const binding = this.binding
    if (binding === undefined) return
    this.authNeeded = await this.probeNeedsAuthorization(binding)
    try {
      const guard = new GuardKitEnforcer(binding, () => Date.now(), () => tzOffsetMin(), this.log)
      if (await guard.isAvailable()) {
        this.enforcer = guard
        this.enforcerKind = 'guardKit'
      }
    } catch (err) {
      logE(this.log, LOG_TAG, `探测系统守护失败: ${errorText(err as Error)}`)
    }
    logI(this.log, LOG_TAG, `enforcer=${this.enforcerKind} needsAuth=${this.authNeeded}`)
    await this.enqueue(async () => {
      await this.syncEnforcer('refresh')
    })
  }

  /**
   * 系统守护能力是否存在(guard 产物)且尚未授权,界面据此显示授权入口。
   * 结果在每次刷新 Enforcer 时更新(授权撤回由扩展的回调触发刷新),这里同步读取缓存。
   */
  isAuthorizationNeeded(): boolean {
    return this.authNeeded
  }

  private async probeNeedsAuthorization(binding: GuardBinding): Promise<boolean> {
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
    logI(this.log, LOG_TAG, '请求系统守护授权')
    try {
      await binding.requestAuth(context)
      this.lastError = ''
    } catch (err) {
      if (isUserCanceled(err as Error)) {
        logI(this.log, LOG_TAG, '用户取消了授权')
      } else {
        this.lastError = errorText(err as Error)
        logE(this.log, LOG_TAG, `授权失败: ${this.lastError}`)
      }
    }
    await this.refreshEnforcer()
  }

  /**
   * 新建规则的草稿(尚未保存,保存时才进入状态)
   * name: 默认名称
   */
  newRuleDraft(name: string): GuardRule {
    return createDefaultRule(util.generateRandomUUID(), this.state.deviceId, Date.now(), name)
  }

  /** 未删除的规则数量,新建规则时用来生成默认名称 */
  ruleCount(): number {
    return this.state.rules.filter((r: GuardRule) => !r.deleted).length
  }

  /**
   * 取规则副本供编辑,修改副本不会影响状态;不存在或已删除返回 undefined
   * ruleId: 规则 ID
   */
  ruleCopy(ruleId: string): GuardRule | undefined {
    const rule = this.findRule(ruleId)
    if (rule === undefined || rule.deleted) return undefined
    return copyRule(rule)
  }

  /**
   * 打开系统应用选择页,返回用户最终选择的 token;用户取消或没有系统守护能力返回 undefined
   * context: UIAbility 上下文
   * selected: 预选的 token
   */
  async pickTokens(context: Object, selected: string[]): Promise<string[] | undefined> {
    const binding = this.binding
    if (binding === undefined) return undefined
    try {
      const tokens = await binding.pickApps(context, selected)
      this.lastError = ''
      logI(this.log, LOG_TAG, `选择应用完成 已选=${selected.length} → ${tokens.length}`)
      return tokens
    } catch (err) {
      if (isUserCanceled(err as Error)) {
        logI(this.log, LOG_TAG, '用户取消了选择应用')
      } else {
        this.lastError = errorText(err as Error)
        logE(this.log, LOG_TAG, `选择应用失败: ${this.lastError}`)
      }
      return undefined
    }
  }

  /**
   * 校验并保存规则(新建或更新):草稿须是规则副本,不能直接传状态里的对象。
   * 停用的规则立即结束进行中的会话并撤销限制。
   * draft: 规则草稿
   */
  saveRule(draft: GuardRule): Promise<SaveRuleResult> {
    let result: SaveRuleResult = { ok: false, error: '', detail: '', ruleId: draft.id }
    return this.enqueue(async () => {
      const verdict = validateRuleDraft(draft, this.state.rules)
      const saved = verdict.rule
      if (!verdict.ok || saved === undefined) {
        result = { ok: false, error: verdict.error ?? 'unknown', detail: verdict.detail ?? '', ruleId: draft.id }
        logW(this.log, LOG_TAG, `saveRule 校验失败 rule=${ruleLabel(draft, draft.id)} error=${result.error}`)
        return
      }
      const now = Date.now()
      saved.updatedAt = now
      saved.deviceId = this.state.deviceId
      const index = this.state.rules.findIndex((r: GuardRule) => r.id === saved.id)
      logI(this.log, LOG_TAG, `saveRule ${index < 0 ? '新建' : '更新'} rule=${ruleLabel(saved, saved.id)} enabled=${saved.enabled}`
        + ` targets=${saved.targets.length} graceLeave=${saved.graceLeaveSec}s intervalCap=${saved.checkInIntervalMin}m`)
      if (index < 0) {
        this.state.rules.push(saved)
      } else {
        this.state.rules[index] = saved
      }
      if (!saved.enabled) this.stopWithLog(saved.id, now, 'rule_disabled')
      this.persist()
      await this.syncEnforcer('saveRule')
      result = { ok: true, error: '', detail: '', ruleId: saved.id }
    }).then(() => result)
  }

  /**
   * 对规则送入 open 事件并得出该打开哪个页面(守门 / 询问 / 已放行)
   * ruleId: 规则 ID
   */
  async openRule(ruleId: string): Promise<RouteTarget> {
    let route: RouteTarget = { kind: 'none', ruleId: '' }
    await this.enqueue(async () => {
      const effects = this.applyEvent(ruleId, { type: 'open', at: Date.now() }, 'ui')
      this.persist()
      await this.syncEnforcer('openRule')
      route = routeAfterOpen(this.state, ruleId, effects)
      logI(this.log, LOG_TAG, `openRule route=${route.kind} rule=${ruleLabel(this.findRule(ruleId), ruleId)}`)
    })
    return route
  }

  /**
   * 对规则开始一次目标会话
   * ruleId: 规则 ID
   * goalText: 目标文字
   * intervalMin: 询问间隔(分钟)
   */
  async startGoal(ruleId: string, goalText: string, intervalMin: number): Promise<CommandResult> {
    const rule = this.findRule(ruleId)
    if (rule === undefined || rule.deleted) return this.reject('no_rule')
    if (this.enforcerKind === 'guardKit' && harmonyTokensOf(rule).length === 0) return this.reject('need_app')
    return this.runCommand(ruleId, (now: number): FsmEvent => ({
      type: 'startGoal',
      at: now,
      sessionId: util.generateRandomUUID(),
      goalText: goalText,
      intervalMin: intervalMin,
    }))
  }

  /**
   * 回答目标进度询问
   * ruleId: 规则 ID
   * answer: done 完成 / notYet 还没 / giveUp 放下
   */
  answer(ruleId: string, answer: CheckInAnswer): Promise<CommandResult> {
    return this.runCommand(ruleId, (now: number): FsmEvent => ({ type: 'answer', at: now, answer: answer }))
  }

  /**
   * 主动结束目标会话
   * ruleId: 规则 ID
   * answer: done 完成 / giveUp 放下
   */
  finish(ruleId: string, answer: FinishAnswer): Promise<CommandResult> {
    return this.runCommand(ruleId, (now: number): FsmEvent => ({ type: 'finish', at: now, finishAnswer: answer }))
  }

  /**
   * 停止并暂停规则:结束进行中的会话,随后撤销该规则的系统限制
   * ruleId: 规则 ID
   */
  stop(ruleId: string): Promise<void> {
    return this.enqueue(async () => {
      this.stopWithLog(ruleId, Date.now(), 'user_stop')
      this.persist()
      await this.syncEnforcer('stop')
    })
  }

  /**
   * 删除规则(保留墓碑与目标,便于解除系统限制)
   * ruleId: 规则 ID
   */
  remove(ruleId: string): Promise<void> {
    return this.enqueue(async () => {
      const now = Date.now()
      const rule = this.findRule(ruleId)
      const session = this.activeSessionOf(ruleId)
      deleteRule(this.state, ruleId, now)
      logI(this.log, LOG_TAG, `deleteRule rule=${ruleLabel(rule, ruleId)}`)
      if (session !== undefined) this.logSessionEnd(rule, ruleId, session, 'rule_delete', 'ui', now)
      this.persist()
      await this.syncEnforcer('remove')
    })
  }

  /**
   * 距离下一次询问的秒数,没有进行中的会话、正在等待回答或离开中返回 0
   * ruleId: 规则 ID
   */
  secondsToCheckIn(ruleId: string): number {
    return secondsToNextCheckIn(this.state, ruleId, Date.now())
  }

  /** Gate 页展示的数据,规则不存在或已停用为 undefined */
  gateInfo(ruleId: string): GateInfo | undefined {
    return gateInfoOf(this.state, ruleId, Date.now(), tzOffsetMin())
  }

  /** 设备时区偏移分钟数,统计分日用 */
  timezoneOffsetMin(): number {
    return tzOffsetMin()
  }

  /**
   * 取走待处理的页面路由(由系统拦截页或通知触发),没有返回 undefined
   */
  takeRoute(): PendingRoute | undefined {
    const route = this.pendingRoute
    this.pendingRoute = undefined
    return route
  }

  /**
   * 通知界面重新读取状态(修订号加一)。所有改动都会自动调用,前台定时结算时手动调用以刷新倒计时。
   */
  touch(): void {
    this.rev++
    AppStorage.setOrCreate<number>(STORAGE_REV, this.rev)
  }

  /**
   * 把事件送入状态机并持久化、同步系统限制
   * ruleId: 规则 ID
   * event: 状态机事件
   */
  dispatch(ruleId: string, event: FsmEvent): Promise<FsmEffect[]> {
    let effects: FsmEffect[] = []
    return this.enqueue(async () => {
      effects = this.applyEvent(ruleId, event, 'dispatch')
      this.persist()
      await this.syncEnforcer('dispatch')
    }).then(() => effects)
  }

  private reject(reason: string): CommandResult {
    this.lastError = ''
    return commandFailed(reason)
  }

  /**
   * 执行一条会话命令:事件在队列里用统一的当前时间生成,被状态机拒绝时 ok 为 false 并带上原因
   * ruleId: 规则 ID
   * build: 由当前时间生成事件
   */
  private async runCommand(ruleId: string, build: (now: number) => FsmEvent): Promise<CommandResult> {
    let effects: FsmEffect[] = []
    let missing = false
    await this.enqueue(async () => {
      const rule = this.findRule(ruleId)
      if (rule === undefined || rule.deleted) {
        missing = true
        return
      }
      // 开始会话会重新启用被停止的规则
      if (!rule.enabled) {
        logI(this.log, LOG_TAG, `开始会话前重新启用规则 rule=${ruleLabel(rule, ruleId)}`)
        rule.enabled = true
        rule.updatedAt = Date.now()
        rule.deviceId = this.state.deviceId
      }
      effects = this.applyEvent(ruleId, build(Date.now()), 'ui')
      this.persist()
      await this.syncEnforcer('command')
    })
    if (missing) return commandFailed('no_rule')
    for (const effect of effects) {
      if (effect.type === 'rejected') return { ok: false, reason: effect.reason ?? 'unknown', effects: effects }
    }
    return { ok: true, reason: '', effects: effects }
  }

  /**
   * 处理从系统拦截页或通知拉起本应用的 want:按 resolveGuardWant 得到的事件顺序送入状态机,
   * 并得出该打开的页面(守门 / 询问),放入待处理路由并通知界面。
   */
  async handleWant(want: Want): Promise<void> {
    await this.drainInbox()
    let route: RouteTarget = { kind: 'none', ruleId: '' }
    await this.enqueue(async () => {
      this.lastWant = `${new Date().toISOString()} ${JSON.stringify(want.parameters ?? {})}`
      const hint = readNoticeHint(want)
      const params = readWantParams(want, this.log)
      const resolution = resolveGuardWant(this.state, params, Date.now())
      const ruleId = resolution.ruleId
      logI(this.log, LOG_TAG, `want 解析 token=${params.token === undefined ? '-' : shortId(params.token)} strategyNames=[${params.strategyNames.join(',')}]`
        + ` → rule=${ruleId === undefined ? '-' : ruleLabel(this.findRule(ruleId), ruleId)} matched=${resolution.matchedStrategy ?? '-'}`
        + ` events=[${resolution.events.map((e: FsmEvent): string => e.type).join(',')}] notice=${hint === undefined ? '-' : hint.action + '/' + hint.strategy}`
        + ` | ${this.stateBrief(Date.now())}`)
      if (ruleId !== undefined) {
        let openEffects: FsmEffect[] = []
        for (const event of resolution.events) {
          const effects = this.applyEvent(ruleId, event, 'want')
          if (event.type === 'open') openEffects = effects
        }
        this.persist()
        await this.syncEnforcer('want')
        route = routeAfterOpen(this.state, ruleId, openEffects)
      } else if (hint !== undefined) {
        route = routeFromNotice(this.state, { action: hint.action, strategy: hint.strategy })
      }
      logI(this.log, LOG_TAG, `want 路由 route=${route.kind}${route.ruleId.length > 0 ? ' rule=' + ruleLabel(this.findRule(route.ruleId), route.ruleId) : ''}`)
    })
    if (route.kind === 'none' || route.kind === 'allow') return
    this.pendingRoute = { target: route, fromSystem: true }
    this.routeSeq++
    AppStorage.setOrCreate<number>(STORAGE_ROUTE_SEQ, this.routeSeq)
  }

  /**
   * 前台时调用:到期的规则补送 tick,让状态机结算
   */
  async settleDue(): Promise<void> {
    await this.drainInbox()
    await this.enqueue(async () => {
      const now = Date.now()
      let changed = false
      for (const rule of this.state.rules) {
        const runtime = this.state.runtime[rule.id]
        if (runtime === undefined) continue
        const wake = nextWakeAt(runtime, rule)
        if (wake !== null && wake <= now) {
          logI(this.log, LOG_TAG, `tick 到期 rule=${ruleLabel(rule, rule.id)} wake=${formatDuration(now - wake)}前`)
          this.applyEvent(rule.id, { type: 'tick', at: now }, 'tick')
          changed = true
        }
      }
      if (changed) {
        this.persist()
        await this.syncEnforcer('tick')
        this.touch()
      }
    }, false)
  }

  /**
   * 合并守护扩展写下的 inbox:本应用会话策略的 start 回调转成 usageDue 送入状态机(幂等,可重复调用),
   * 处理过的文件逐个删除;实验场的 lab_ 事件留给实验场页面自己清理。启动、收到 want 与前台定时结算时都会调用。
   */
  async drainInbox(): Promise<void> {
    let authChanged = false
    await this.enqueue(async () => {
      let items: InboxItem[] = []
      try {
        items = this.inbox.readAll().filter((item: InboxItem) => !item.entry.name.startsWith(LAB_PREFIX))
      } catch (err) {
        logE(this.log, LOG_TAG, `读取 inbox 失败: ${errorText(err as Error)}`)
        return
      }
      if (items.length === 0) return
      const now = Date.now()
      // late = 事件写入 inbox 的时刻距现在多久:扩展回调发生时应用不在前台,这里是回到前台才结算的
      logI(this.log, LOG_TAG, `inbox 读到 ${items.length} 条: ${items.map((item: InboxItem): string =>
        `${item.entry.kind}(${item.entry.name === '' ? '-' : item.entry.name}) late=${formatDuration(now - item.entry.at)}`).join(' ')}`)
      const result = inboxToEvents(this.state, items.map((item: InboxItem) => item.entry))
      for (const ruleEvents of result.ruleEvents) {
        for (const event of ruleEvents.events) {
          this.applyEvent(ruleEvents.ruleId, event, 'inbox')
        }
      }
      for (const item of items) {
        this.inbox.remove(item.file)
      }
      authChanged = result.authChanged
      logI(this.log, LOG_TAG, `inbox 结算 → rules=${result.ruleEvents.length} authChanged=${authChanged}`)
      if (result.ruleEvents.length > 0) {
        this.persist()
        await this.syncEnforcer('inbox')
        this.touch()
      }
    }, false)
    // refreshEnforcer 自己会排队,不能在上面的任务里调用,否则会等待自己
    if (authChanged) await this.refreshEnforcer()
  }

  /**
   * 设置是否允许发通知(扩展进程读的是旁路文件,所以同时写文件)。系统层面的通知授权由界面另行申请。
   * enabled: 是否允许
   */
  setNotificationsEnabled(enabled: boolean): Promise<void> {
    return this.enqueue(async () => {
      const settings = this.state.settings
      settings.notificationsEnabled = enabled
      settings.updatedAt = Date.now()
      settings.deviceId = this.state.deviceId
      logI(this.log, LOG_TAG, `通知开关 enabled=${enabled}`)
      this.persist()
      this.syncNotifyFlag()
    })
  }

  /** 把 Settings.notificationsEnabled 同步到扩展读取的旁路文件 */
  private syncNotifyFlag(): void {
    try {
      this.inbox.writeNotifyFlag(this.state.settings.notificationsEnabled)
    } catch (err) {
      logE(this.log, LOG_TAG, `写通知开关失败: ${errorText(err as Error)}`)
    }
  }

  /**
   * 规则当前所处阶段,界面展示用
   */
  phaseOfRule(ruleId: string): RuntimePhase {
    const runtime = this.state.runtime[ruleId]
    if (runtime === undefined) return 'idle'
    return phaseOf(runtime)
  }

  private findRule(ruleId: string): GuardRule | undefined {
    for (const rule of this.state.rules) {
      if (rule.id === ruleId) return rule
    }
    return undefined
  }

  /**
   * 把事件送入状态机并记录结果
   * ruleId: 规则 ID
   * event: 状态机事件
   * cause: 事件来源,写进日志(ui 界面操作 / want 系统拦截页或通知 / inbox 扩展回调 / tick 前台结算 / dispatch 外部直接派发)
   */
  private applyEvent(ruleId: string, event: FsmEvent, cause: string): FsmEffect[] {
    const rule = this.findRule(ruleId)
    if (rule === undefined) {
      logW(this.log, LOG_TAG, `事件被丢弃:规则不存在 rule=${ruleLabel(undefined, ruleId)} ev=${describeEvent(event, tzOffsetMin())} by=${cause}`)
      return []
    }
    const empty: RuleRuntime = { ruleId: ruleId }
    const runtime = this.state.runtime[ruleId] ?? empty
    const result = step(runtime, rule, event, { deviceId: this.state.deviceId, tzOffsetMin: tzOffsetMin() })
    this.state.runtime[ruleId] = result.runtime
    for (const effect of result.effects) {
      if (effect.type === 'sessionEnded' && effect.session !== undefined) {
        this.state.sessions.push(effect.session)
      }
    }
    this.logStep(rule, event, runtime, result.runtime, result.effects, cause)
    return result.effects
  }

  /**
   * 记一条状态机转移:事件、阶段变化、效果和转移后的会话;空转的 tick 不记,会话结束另记一条
   */
  private logStep(rule: GuardRule, event: FsmEvent, before: RuleRuntime, after: RuleRuntime, effects: FsmEffect[], cause: string): void {
    const phaseBefore = describePhase(before)
    const phaseAfter = describePhase(after)
    if (event.type === 'tick' && effects.length === 0 && phaseBefore === phaseAfter) return
    const label = ruleLabel(rule, rule.id)
    logI(this.log, LOG_TAG, `step rule=${label} ev=${describeEvent(event, tzOffsetMin())} by=${cause} phase=${phaseBefore}→${phaseAfter}`
      + ` effects=${describeEffects(effects)} session=${describeSession(after.session, event.at, tzOffsetMin())}`)
    for (const effect of effects) {
      if (effect.type === 'sessionEnded' && effect.session !== undefined) {
        this.logSessionEnd(rule, rule.id, effect.session, endReasonOf(event), cause, event.at)
      }
    }
  }

  /**
   * 记一条会话结束:原因、来源、起止与已用时长,排查"会话为什么没了"看这一条
   * rule: 所属规则,可为空
   * ruleId: 规则 ID
   * session: 已结束(或即将被结束)的会话
   * reason: 结束原因(answer_done / answer_giveUp / finish_done / finish_giveUp / rule_disabled / user_stop / rule_delete / settle_*)
   * cause: 事件来源
   * now: 结算时刻
   */
  private logSessionEnd(rule: GuardRule | undefined, ruleId: string, session: Session, reason: string, cause: string, now: number): void {
    logI(this.log, LOG_TAG, `session END reason=${reason} by=${cause} rule=${ruleLabel(rule, ruleId)} ${describeSession(session, now, tzOffsetMin())}`)
  }

  /** 规则当前进行中的会话,没有返回 undefined */
  private activeSessionOf(ruleId: string): Session | undefined {
    const session = this.state.runtime[ruleId]?.session
    if (session === undefined || session.status !== 'active') return undefined
    return session
  }

  /**
   * 停止规则并记日志:进行中的会话被归档时记一条 session END
   * ruleId: 规则 ID
   * now: 当前时间戳
   * reason: 结束原因
   */
  private stopWithLog(ruleId: string, now: number, reason: string): void {
    const rule = this.findRule(ruleId)
    const session = this.activeSessionOf(ruleId)
    stopRule(this.state, ruleId, now)
    logI(this.log, LOG_TAG, `stopRule reason=${reason} rule=${ruleLabel(rule, ruleId)} hadSession=${session !== undefined}`)
    // stopRule 原地改了会话(status / endedAt),这里拿到的是已归档的状态
    if (session !== undefined) this.logSessionEnd(rule, ruleId, session, reason, 'ui', now)
  }

  /**
   * 当前状态的一行摘要:规则数与每条有会话的规则的阶段,在启动与收到 want 时记录,
   * 用来回答"这时候到底有没有进行中的会话"
   * now: 当前时间戳
   */
  private stateBrief(now: number): string {
    let enabled = 0
    let total = 0
    const active: string[] = []
    for (const rule of this.state.rules) {
      if (rule.deleted) continue
      total++
      if (rule.enabled) enabled++
      const runtime = this.state.runtime[rule.id]
      if (runtime !== undefined && phaseOf(runtime) !== 'idle') {
        active.push(`${ruleLabel(rule, rule.id)}:${phaseOf(runtime)} ${describeSession(runtime.session, now, tzOffsetMin())}`)
      }
    }
    return `rules=${total}(启用${enabled}) sessions=${this.state.sessions.length} active=[${active.join(' | ')}]`
  }

  private persist(): void {
    try {
      this.store.save(this.state)
    } catch (err) {
      logE(this.log, LOG_TAG, `保存状态失败: ${errorText(err as Error)}`)
    }
  }

  /**
   * 让系统限制与当前状态一致
   * cause: 触发同步的原因,写进失败日志
   */
  private async syncEnforcer(cause: string): Promise<void> {
    try {
      await this.enforcer.sync(this.state)
      this.lastError = ''
    } catch (err) {
      this.lastError = errorText(err as Error)
      logE(this.log, LOG_TAG, `同步系统限制失败 by=${cause} kind=${this.enforcerKind}: ${this.lastError}`)
    }
  }

  /**
   * 串行执行任务;完成后通知界面刷新
   * task: 任务
   * notify: 是否在完成后通知界面,周期性的结算与 inbox 读取传 false,有变化时自行通知
   */
  private enqueue(task: () => Promise<void>, notify: boolean = true): Promise<void> {
    const run = this.chain.then(() => task())
    this.chain = run.then(
      () => {
        if (notify) this.touch()
      },
      () => {},
    )
    return run
  }
}
