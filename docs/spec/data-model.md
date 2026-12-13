# 数据模型

模型用 TypeScript 接口描述,各端按自己的语言翻译。注释格式统一为 `参数: 含义`。

## 同步元数据

```ts
/**
 * deviceId: 最后修改该实体的设备标识
 * schemaVersion: 数据结构版本,用于跨版本迁移(当前为 1)
 * updatedAt: 最后修改时间戳(毫秒),合并时取较新者,相同则比较 deviceId
 * deleted: 软删除标记(墓碑),删除后保留记录,避免同步时被旧数据复活
 */
interface SyncMeta {
  deviceId: string
  schemaVersion: number
  updatedAt: number
  deleted: boolean
}
```

## 受控目标

```ts
/**
 * kind: 目标类型(web 域名 / android 包名 / ios 选择集 / harmony token)
 * value: 域名、包名,或系统不透明数据(iOS 为序列化的 FamilyActivitySelection,鸿蒙为 token)
 * label: 展示名称(Chrome 为域名,Android 为应用名;iOS 和鸿蒙拿不到,可为空)
 * pathPrefix: 仅 web 使用,限定路径前缀,如 /shorts
 * addedAt: 添加时间戳
 */
interface GuardTarget {
  kind: 'web' | 'android' | 'ios' | 'harmony'
  value: string
  label?: string
  pathPrefix?: string
  addedAt: number
}
```

目标的唯一键为 `kind|value|pathPrefix`(pathPrefix 为空时取空串)。

## 规则

```ts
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
 * graceLeaveSec: 离开目标后会话保留的宽限秒数;默认策略超过才结束。Android 不读该字段,改为目标被收起(回到桌面、熄屏、锁屏)连续满 3 分钟才结束,切到别的应用只暂停,此字段为跨端兼容保留
 * maxNotDoneCount: 连续“还没完成”达到多少次后升级提醒
 * strictness: 绕过强度(none 无法绕过 / friction 摩擦解锁 / relaxed 宽松)
 */
interface GuardRule extends SyncMeta {
  id: string
  name: string
  targets: GuardTarget[]
  enabled: boolean
  mode: 'time' | 'goal' | 'ask'
  defaultDurationMin: number
  durationOptionsMin: number[]
  lockoutMin: number
  checkInIntervalMin: number
  graceLeaveSec: number
  maxNotDoneCount: number
  strictness: 'none' | 'friction' | 'relaxed'
}
```

与最初计划相比的调整:新增 `durationOptionsMin`(档位,最大值是时长上限,否则每次都能随意选很长的时间,时间控制就没有约束力);`checkInIntervalMin` 的含义改为询问间隔的上限。

## 会话

```ts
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
 * closedAt: 仅 Android 进行中的会话使用:目标被“收起”(回到桌面、熄屏、锁屏)的起始时间戳;切到别的应用(后台)或在目标内时为空。超过 3 分钟没回来会话结束;回来或结束时清除,历史会话里不会有它。其他平台不读也不写
 * awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉;从没离开过为空
 * emergency: 是否为紧急解锁产生的会话
 * usageQuotaMin: 仅鸿蒙使用:按使用量计时的额度(分钟),由系统共享时长策略只累计所选应用的前台使用,有值时墙钟不让会话到期,此时 deadlineAt 只是 24 小时兜底。其他平台不读也不写,读到直接忽略
 * targetValue: 触发本次会话的目标标识(网站域名或应用包名),统计按它展示;旧数据或事件没带时没有这个字段
 * targetLabel: 触发目标的展示名(网站为域名,应用为应用名),统计里直接显示;没有时展示 targetValue
 * checkIns: 询问记录(时间与回答)
 * status: 会话状态(active 进行中 / ended 用户自己结束 / expired 时间到被拦截)
 */
interface Session extends SyncMeta {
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
  closedAt?: number
  awayMs?: number
  emergency?: boolean
  usageQuotaMin?: number
  targetValue?: string
  targetLabel?: string
  checkIns: { at: number; answer: 'done' | 'notYet' | 'giveUp' }[]
  status: 'active' | 'ended' | 'expired'
}
```

状态含义:

- `active`:进行中
- `ended`:用户自己结束的:离开超过宽限期(Android 为收起超过 3 分钟),或目标会话回答“完成了”或“放弃”,或规则被停用、删除而中止。系统不区分“完成”和“放弃”,因为那是用户自己说的,无法验证
- `expired`:时间控制会话到期,被拦截

旧版本的 `completed` 和 `abandoned` 统一当作 `ended`:读取本地数据和导入文件时转换。

## 运行态(仅本设备)

```ts
/**
 * ruleId: 所属规则
 * session: 进行中的会话,没有则为空
 * lockedUntil: 锁定截止时间戳,未锁定为空
 * emergencyDay: 紧急解锁计数所属的本地日(YYYY-MM-DD)
 * emergencyUsed: 当日已用紧急解锁次数
 */
interface RuleRuntime {
  ruleId: string
  session?: Session
  lockedUntil?: number
  emergencyDay?: string
  emergencyUsed?: number
}
```

## 全局设置

```ts
/**
 * notificationsEnabled: 是否允许系统通知兜底
 */
interface Settings extends SyncMeta {
  notificationsEnabled: boolean
}
```

## 常量

- `GOAL_MIN_LENGTH` = 2:目标文本去掉首尾空白后的最小长度,按 Unicode 码点计数
- `CHECKIN_OPTIONS_MIN` = [5, 10, 15, 30]:询问间隔的候选档位(分钟)
- `CHECKIN_REPROMPT_MS` = 120000:弹出询问后无回答,多久再次提醒
- `ESCALATE_MIN_INTERVAL_MIN` = 1:升级提醒时询问间隔缩短的下限(分钟)
- `EMERGENCY_UNLOCK_MIN` = 5:紧急解锁给出的时长(分钟)
- `EMERGENCY_LIMIT_PER_DAY`:none 为 0,friction 为 1,relaxed 为 3

新规则默认值:`mode=ask`、`defaultDurationMin=15`、`durationOptionsMin=[5,10,15,30]`、`lockoutMin=30`、`checkInIntervalMin=15`、`graceLeaveSec=600`、`maxNotDoneCount=3`、`strictness=friction`、`enabled=true`。

## 数据分类

- **可同步**:规则(参数、web 和 android 目标)、全局设置、已结束的会话(只增不改)
- **仅本设备**:iOS 和鸿蒙的目标(token 不含应用信息,不可跨设备复用)、运行态(进行中会话、锁定、紧急解锁计数)

首期不做同步,但所有实体都带 `SyncMeta`,JSON 导入导出走与同步相同的合并规则(见 `merge.md`)。
