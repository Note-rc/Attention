// 数据模型(ArkTS 严格模式),与 docs/spec/data-model.md 保持一致。

/**
 * deviceId: 最后修改该实体的设备标识
 * schemaVersion: 数据结构版本,用于跨版本迁移(当前为 1)
 * updatedAt: 最后修改时间戳(毫秒),合并时取较新者,相同则比较 deviceId
 * deleted: 软删除标记(墓碑),删除后保留记录,避免同步时被旧数据复活
 */
export interface SyncMeta {
  deviceId: string
  schemaVersion: number
  updatedAt: number
  deleted: boolean
}

export type TargetKind = 'web' | 'android' | 'ios' | 'harmony'

/**
 * kind: 目标类型(web / android / ios / harmony)
 * value: 域名、包名,或系统不透明数据
 * label: 展示名称
 * pathPrefix: 仅 web 使用,限定路径前缀
 * addedAt: 添加时间戳
 */
export interface GuardTarget {
  kind: TargetKind
  value: string
  label?: string
  pathPrefix?: string
  addedAt: number
}

/**
 * id: 规则唯一标识
 * name: 规则名称
 * targets: 受控目标列表
 * enabled: 是否启用
 * checkInIntervalMin: 目标询问间隔上限(分钟),守门页只能选不大于它的档位
 * graceLeaveSec: 离开宽限秒数(托管平台不生效)
 * maxNotDoneCount: 连续“还没完成”达到多少次后升级提醒
 */
export interface GuardRule extends SyncMeta {
  id: string
  name: string
  targets: GuardTarget[]
  enabled: boolean
  checkInIntervalMin: number
  graceLeaveSec: number
  maxNotDoneCount: number
}

export type CheckInAnswer = 'done' | 'notYet' | 'giveUp'
export type FinishAnswer = 'done' | 'giveUp'
export type SessionStatus = 'active' | 'ended'

export interface CheckInRecord {
  at: number
  answer: CheckInAnswer
}

/**
 * id: 会话唯一标识
 * ruleId: 所属规则
 * startedAt: 开始时间戳
 * targetValue: 触发本次会话的目标(域名或包名),事件没带时没有
 * targetLabel: 触发目标的展示名,事件没带时没有
 * endedAt: 结束时间戳(进行中为空)
 * goalText: 本次目标文本
 * checkInIntervalMin: 当前询问间隔(分钟),升级提醒时会被缩短
 * nextCheckInAt: 下一次询问时间戳
 * awaitingAnswerSince: 已弹出询问、正在等待回答的起始时间戳,未询问时为空
 * leftAt: 用户离开目标的时间戳,在目标内时为空
 * awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉
 * checkIns: 询问记录
 * status: 会话状态(active 进行中 / ended 已结束)
 */
export interface Session extends SyncMeta {
  id: string
  ruleId: string
  startedAt: number
  targetValue?: string
  targetLabel?: string
  endedAt?: number
  goalText: string
  checkInIntervalMin: number
  nextCheckInAt: number
  awaitingAnswerSince?: number
  leftAt?: number
  awayMs?: number
  checkIns: CheckInRecord[]
  status: SessionStatus
}

/**
 * ruleId: 所属规则
 * session: 进行中的会话,没有则为空
 */
export interface RuleRuntime {
  ruleId: string
  session?: Session
}

export interface Settings extends SyncMeta {
  notificationsEnabled: boolean
}

export interface FsmContext {
  deviceId: string
  tzOffsetMin: number
}

export type FsmEventType =
  | 'open'
  | 'startGoal'
  | 'tick'
  | 'answer'
  | 'finish'
  | 'leave'
  | 'return'
  | 'usageDue'

export interface FsmEvent {
  type: FsmEventType
  at: number
  sessionId?: string
  goalText?: string
  intervalMin?: number
  answer?: CheckInAnswer
  finishAnswer?: FinishAnswer
  targetValue?: string
  targetLabel?: string
}

export type RejectReason =
  | 'session_active'
  | 'goal_too_short'
  | 'invalid_interval'
  | 'no_prompt'
  | 'no_goal_session'

export interface FsmEffect {
  type: 'gate' | 'allow' | 'promptCheckIn' | 'suggestLeave' | 'sessionEnded' | 'rejected'
  reason?: RejectReason
  session?: Session
}

export interface FsmResult {
  runtime: RuleRuntime
  effects: FsmEffect[]
}

export type RuntimePhase = 'idle' | 'goalSession' | 'checkIn'

export interface AppState {
  rules: GuardRule[]
  runtime: Record<string, RuleRuntime>
  sessions: Session[]
  settings: Settings
  deviceId: string
}

export interface ExportPayload {
  version: number
  exportedAt?: number
  rules: GuardRule[]
  sessions: Session[]
  settings?: Settings
}
