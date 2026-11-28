// 数据模型,与 docs/spec/data-model.md 保持一致。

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
 * kind: 目标类型(web 域名 / android 包名 / ios 选择集 / harmony token)
 * value: 域名、包名,或系统不透明数据
 * label: 展示名称
 * pathPrefix: 仅 web 使用,限定路径前缀,如 /shorts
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

/**
 * patch: 待生效的字段改动
 * effectiveAt: 生效时间戳
 */
export interface PendingChange {
  patch: Partial<GuardRule>
  effectiveAt: number
}

/**
 * id: 规则唯一标识
 * name: 规则名称,如“短视频”“资讯”
 * targets: 受控目标列表,同一规则下的多个目标共用同一套设置
 * enabled: 是否启用
 * mode: 守门模式(time 时间控制 / goal 计划目标 / ask 每次询问)
 * defaultDurationMin: 时间控制守门页默认选中的时长(分钟),仅影响默认选项
 * durationOptionsMin: 时间控制可选的时长档位(分钟),最大值即时长上限
 * lockoutMin: 超时后的锁定时长(分钟),0 表示仅拦截当次
 * checkInIntervalMin: 计划目标询问间隔的上限(分钟),守门页只能选不大于它的档位
 * graceLeaveSec: 离开目标后会话保留的宽限秒数;离开期间会话暂停,回来接着算,超过才结束
 * maxNotDoneCount: 连续“还没完成”达到多少次后升级提醒
 * strictness: 绕过强度(none 无法绕过 / friction 摩擦解锁 / relaxed 宽松)
 * pendingChange: 待生效的放宽改动(收紧立即生效,放宽需等冷静期到 effectiveAt 才应用)
 */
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
  pendingChange?: PendingChange
}

export type CheckInAnswer = 'done' | 'notYet' | 'giveUp'
export type SessionStatus = 'active' | 'completed' | 'expired' | 'abandoned'

/**
 * at: 回答时间戳
 * answer: 回答内容(done 完成 / notYet 还没 / giveUp 放弃)
 */
export interface CheckInRecord {
  at: number
  answer: CheckInAnswer
}

/**
 * id: 会话唯一标识
 * ruleId: 所属规则
 * mode: 本次会话模式
 * startedAt: 开始时间戳
 * endedAt: 结束时间戳(进行中为空)
 * deadlineAt: 时间控制的到期时间戳(目标模式为空);只在使用时流逝,离开期间暂停,返回时顺延
 * goalText: 本次目标文本
 * checkInIntervalMin: 当前询问间隔(分钟),升级提醒时会被缩短
 * nextCheckInAt: 下一次询问时间戳
 * awaitingAnswerSince: 已弹出询问、正在等待回答的起始时间戳,未询问时为空
 * leftAt: 用户离开目标的时间戳,在目标内时为空
 * awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉;从没离开过为空
 * emergency: 是否为紧急解锁产生的会话
 * checkIns: 询问记录(时间与回答)
 * status: 会话状态(active / completed / expired / abandoned)
 */
export interface Session extends SyncMeta {
  id: string
  ruleId: string
  mode: 'time' | 'goal'
  startedAt: number
  endedAt?: number
  deadlineAt?: number
  goalText?: string
  checkInIntervalMin?: number
  nextCheckInAt?: number
  awaitingAnswerSince?: number
  leftAt?: number
  awayMs?: number
  emergency?: boolean
  checkIns: CheckInRecord[]
  status: SessionStatus
}

/**
 * ruleId: 所属规则
 * session: 进行中的会话,没有则为空
 * lockedUntil: 锁定截止时间戳,未锁定为空
 * emergencyDay: 紧急解锁计数所属的本地日(YYYY-MM-DD)
 * emergencyUsed: 当日已用紧急解锁次数
 */
export interface RuleRuntime {
  ruleId: string
  session?: Session
  lockedUntil?: number
  emergencyDay?: string
  emergencyUsed?: number
}

/**
 * value: 待生效的冷静期(分钟)
 * effectiveAt: 生效时间戳
 */
export interface PendingCooldown {
  value: number
  effectiveAt: number
}

/**
 * cooldownMin: 放宽规则的冷静期(分钟),默认 10,0 表示不设冷静期
 * pendingCooldown: 待生效的冷静期缩短(缩短冷静期本身也属于放宽)
 * notificationsEnabled: 是否允许系统通知兜底
 */
export interface Settings extends SyncMeta {
  cooldownMin: number
  pendingCooldown?: PendingCooldown
  notificationsEnabled: boolean
}

// ---- 状态机的事件与效果 ----

/**
 * deviceId: 当前设备标识,写入新建会话的同步元数据
 * tzOffsetMin: 设备时区相对 UTC 的偏移分钟数(东八区为 480),用于计算本地日
 */
export interface FsmContext {
  deviceId: string
  tzOffsetMin: number
}

export type FsmEvent =
  | { type: 'open'; at: number }
  | { type: 'startTime'; at: number; sessionId: string; durationMin: number }
  | { type: 'startGoal'; at: number; sessionId: string; goalText: string; intervalMin: number }
  | { type: 'tick'; at: number }
  | { type: 'answer'; at: number; answer: CheckInAnswer }
  | { type: 'finish'; at: number; answer: 'done' | 'giveUp' }
  | { type: 'leave'; at: number }
  | { type: 'return'; at: number }
  | { type: 'emergencyUnlock'; at: number; sessionId: string }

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

export type FsmEffect =
  | { type: 'gate' }
  | { type: 'allow' }
  | { type: 'block'; reason: 'expired' | 'lockout' }
  | { type: 'promptCheckIn' }
  | { type: 'suggestLeave' }
  | { type: 'sessionEnded'; session: Session }
  | { type: 'rejected'; reason: RejectReason }

/**
 * runtime: 处理事件后的新运行态
 * effects: 本次事件产生的效果(按顺序)
 */
export interface FsmResult {
  runtime: RuleRuntime
  effects: FsmEffect[]
}
