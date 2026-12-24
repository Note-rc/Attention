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
 * checkInIntervalMin: 目标询问间隔的上限(分钟),守门页只能选不大于它的档位
 * graceLeaveSec: 离开目标后会话保留的宽限秒数;默认策略超过才结束。Android 不读该字段,改为目标被收起(回到桌面、熄屏、锁屏)连续满 3 分钟才结束,切到别的应用只暂停,此字段为跨端兼容保留
 * maxNotDoneCount: 连续“还没完成”达到多少次后升级提醒
 */
interface GuardRule extends SyncMeta {
  id: string
  name: string
  targets: GuardTarget[]
  enabled: boolean
  checkInIntervalMin: number
  graceLeaveSec: number
  maxNotDoneCount: number
}
```

规则只有一种玩法:每次打开先写目标,之后定期询问。没有时长上限、锁定期、紧急解锁,也就没有“守门模式”和“绕过强度”两个选项。`checkInIntervalMin` 是询问间隔的上限。

## 会话

```ts
/**
 * id: 会话唯一标识
 * ruleId: 所属规则
 * startedAt: 开始时间戳
 * endedAt: 结束时间戳(进行中为空)
 * goalText: 本次目标文本
 * checkInIntervalMin: 当前询问间隔(分钟),升级提醒时会被缩短
 * nextCheckInAt: 下一次询问时间戳
 * awaitingAnswerSince: 已弹出询问、正在等待回答的起始时间戳,未询问时为空
 * leftAt: 用户离开目标的时间戳,在目标内时为空
 * closedAt: 仅 Android 进行中的会话使用:目标被“收起”(回到桌面、熄屏、锁屏)的起始时间戳;切到别的应用(后台)或在目标内时为空。超过 3 分钟没回来会话结束;回来或结束时清除,历史会话里不会有它。其他平台不读也不写
 * awayMs: 已经回来的离开累计时长(毫秒),统计使用时长时要扣掉;从没离开过为空
 * targetValue: 触发本次会话的目标标识(网站域名或应用包名),统计按它展示;事件没带时没有这个字段
 * targetLabel: 触发目标的展示名(网站为域名,应用为应用名),统计里直接显示;没有时展示 targetValue
 * checkIns: 询问记录(时间与回答)
 * status: 会话状态(active 进行中 / ended 已结束)
 */
interface Session extends SyncMeta {
  id: string
  ruleId: string
  startedAt: number
  endedAt?: number
  goalText: string
  checkInIntervalMin: number
  nextCheckInAt: number
  awaitingAnswerSince?: number
  leftAt?: number
  closedAt?: number
  awayMs?: number
  targetValue?: string
  targetLabel?: string
  checkIns: { at: number; answer: 'done' | 'notYet' | 'giveUp' }[]
  status: 'active' | 'ended'
}
```

状态含义:

- `active`:进行中
- `ended`:已结束:离开超过宽限期(Android 为收起超过 3 分钟),或回答“完成了”或“放弃”,或主动结束,或连续达到强制结束次数(`FORCE_END_NOT_DONE_COUNT`,10 次)“还没完成”,或规则被停用、删除而中止。系统不区分“完成”和“放弃”,因为那是用户自己说的,无法验证

旧版本的 `completed` 和 `abandoned` 统一当作 `ended`:读取本地数据和导入文件时转换。

旧版本的时间控制会话(`mode` 为 `time`,或状态为 `expired`,或没有 `goalText`)已不再存在:读取本地数据和导入文件时直接丢弃,不做迁移。旧规则里多余的字段(`mode`、`defaultDurationMin`、`durationOptionsMin`、`lockoutMin`、`strictness`)读取时忽略,原来的时间控制和“每次询问”规则因此自动成为普通规则。运行态里旧的 `lockedUntil`、`emergencyDay`、`emergencyUsed` 同样忽略。

## 运行态(仅本设备)

```ts
/**
 * ruleId: 所属规则
 * session: 进行中的会话,没有则为空
 */
interface RuleRuntime {
  ruleId: string
  session?: Session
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
- `CHECKIN_OPTIONS_MIN` = [5, 10, 15]:询问间隔的候选档位(分钟)
- `CHECKIN_REPROMPT_MS` = 120000:弹出询问后无回答,多久再次提醒
- `ESCALATE_MIN_INTERVAL_MIN` = 1:升级提醒时询问间隔缩短的下限(分钟)
- `FORCE_END_NOT_DONE_COUNT` = 10:连续回答“还没完成”达到多少次后强制结束本次会话

新规则默认值:`checkInIntervalMin=15`、`graceLeaveSec=600`、`maxNotDoneCount=3`、`enabled=true`。

## 数据分类

- **可同步**:规则(参数、web 和 android 目标)、全局设置、已结束的会话(只增不改)
- **仅本设备**:iOS 和鸿蒙的目标(token 不含应用信息,不可跨设备复用)、运行态(进行中会话)

首期不做同步,但所有实体都带 `SyncMeta`,JSON 导入导出走与同步相同的合并规则(见 `merge.md`)。
