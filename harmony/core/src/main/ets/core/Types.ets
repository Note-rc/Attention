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

export type RuleMode = 'time' | 'goal' | 'ask'
export type Strictness = 'none' | 'friction' | 'relaxed'

export interface GuardRule extends SyncMeta {
  id: string
  name: string
  targets: GuardTarget[]
  enabled: boolean
  mode: RuleMode
  defaultDurationMin: number
  durationOptionsMin: number[]
  lockoutMin: number
  checkInIntervalMin: number
  graceLeaveSec: number
  maxNotDoneCount: number
  strictness: Strictness
}

export type CheckInAnswer = 'done' | 'notYet' | 'giveUp'
export type FinishAnswer = 'done' | 'giveUp'
export type SessionStatus = 'active' | 'ended' | 'expired'
export type SessionMode = 'time' | 'goal'

export interface CheckInRecord {
  at: number
  answer: CheckInAnswer
}

export interface Session extends SyncMeta {
  id: string
  ruleId: string
  mode: SessionMode
  startedAt: number
  targetValue?: string
  targetLabel?: string
  endedAt?: number
  deadlineAt?: number
  goalText?: string
  checkInIntervalMin?: number
  nextCheckInAt?: number
  awaitingAnswerSince?: number
  leftAt?: number
  awayMs?: number
  emergency?: boolean
  /**
   * 按使用量计时的额度(分钟),仅鸿蒙端使用:有值表示额度由系统共享时长策略只累计所选应用的前台使用,
   * 墙钟不会让会话到期,由额度用尽的回调(usageDue)结算;此时 deadlineAt 只是兜底时限(见 USAGE_SESSION_MAX_MS)。
   * 其他平台的实现读到这个字段会直接忽略。
   */
  usageQuotaMin?: number
  checkIns: CheckInRecord[]
  status: SessionStatus
}

export interface RuleRuntime {
  ruleId: string
  session?: Session
  lockedUntil?: number
  emergencyDay?: string
  emergencyUsed?: number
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
  | 'startTime'
  | 'startGoal'
  | 'tick'
  | 'answer'
  | 'finish'
  | 'leave'
  | 'return'
  | 'emergencyUnlock'
  | 'usageDue'

export interface FsmEvent {
  type: FsmEventType
  at: number
  sessionId?: string
  durationMin?: number
  /** 仅 startTime:时长按使用量计(会话记录 usageQuotaMin,墙钟不结算),由支持共享时长策略的平台设置 */
  byUsage?: boolean
  goalText?: string
  intervalMin?: number
  answer?: CheckInAnswer
  finishAnswer?: FinishAnswer
  targetValue?: string
  targetLabel?: string
}

export type RejectReason =
  | 'locked'
  | 'session_active'
  | 'mode_not_allowed'
  | 'invalid_duration'
  | 'goal_too_short'
  | 'invalid_interval'
  | 'no_prompt'
  | 'no_goal_session'
  | 'emergency_not_allowed'
  | 'not_locked'
  | 'emergency_limit'

export type BlockReason = 'expired' | 'lockout'

export interface FsmEffect {
  type: 'gate' | 'allow' | 'block' | 'promptCheckIn' | 'suggestLeave' | 'sessionEnded' | 'rejected'
  reason?: BlockReason | RejectReason
  session?: Session
}

export interface FsmResult {
  runtime: RuleRuntime
  effects: FsmEffect[]
}

export type RuntimePhase = 'idle' | 'timeSession' | 'goalSession' | 'checkIn' | 'blocked'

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
