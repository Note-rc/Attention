# 会话状态机

产品只做一件事:每次打开受控目标时,先问一句“这次想做什么”,之后定期回头问一句“做到了吗”。没有时长上限、没有强制拦截、没有锁定期。

状态机是纯函数:

```
step(runtime, rule, event, ctx) -> { runtime, effects }
nextWakeAt(runtime, rule, closedGraceMs = null) -> timestamp | null
```

- `runtime`:该规则的运行态 `RuleRuntime`
- `rule`:该规则当前的 `GuardRule`
- `ctx`:`{ deviceId, tzOffsetMin, closedGraceMs? }`;后者仅 Android 使用,默认为空(走 `graceLeaveSec` 宽限策略),Android 引擎设为 3 分钟,并给 `nextWakeAt` 传入相同的值
- 不读时钟:时间只来自事件的 `at`;不生成 ID:会话 ID 由事件传入

## 状态图

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Gate: open
    Gate --> GoalSession: startGoal
    GoalSession --> CheckIn: 询问时刻到达
    CheckIn --> Ended: done、giveUp 或连续 10 次 notYet
    CheckIn --> GoalSession: notYet(< 10 次)
    GoalSession --> Ended: finish
    GoalSession --> Ended: 离开超过宽限期
    Ended --> Idle
```

`Idle`、`Gate`、`Ended` 不单独存储,由运行态推导:

- 有进行中会话 → GoalSession(`awaitingAnswerSince` 不为空时处于 CheckIn)
- 否则 → Idle,`open` 时进入 Gate

## 事件

- `open { at }`:用户打开了受控目标
- `startGoal { at, sessionId, goalText, intervalMin, targetValue?, targetLabel? }`:在 Gate 里填写目标
- `tick { at }`:定时唤醒,推进时间相关的转移
- `answer { at, answer }`:回答询问,`answer` 为 `done` / `notYet` / `giveUp`
- `finish { at, answer }`:用户主动结束会话(不必等询问),`answer` 为 `done` / `giveUp`
- `leave { at, closed? }`:用户离开了目标(所有该目标的标签页或界面都已关闭)。`closed` 仅 Android 使用,默认 false,表示离开的方式是“收起”(回到桌面、熄屏、锁屏)而不是切到别的应用
- `return { at }`:用户回到了目标
- `usageDue { at }`:仅托管平台(iOS / 鸿蒙)使用,系统确认当前计时段用量已满

`targetValue` / `targetLabel` 是可选的:调用方告诉状态机“这次是哪个网站/应用触发的”(域名或包名、展示名)。状态机不解释它们,只原样写进新建会话的同名字段,供统计按网站/应用展示。为空串或没带时,会话里**不写**这两个字段(序列化时省略,不要写成 `null` 或空串),这样没有目标信息的旧向量和旧数据保持不变。

## 效果

- `gate`:需要展示守门页
- `allow`:放行
- `promptCheckIn`:需要弹出目标询问(重复提醒时也会再次出现)
- `suggestLeave`:连续“还没完成”达到上限,建议离开
- `sessionEnded { session }`:会话结束,调用方应把它写入历史
- `rejected { reason }`:事件不合法,状态不变。`reason` 取值:`session_active`、`goal_too_short`、`invalid_interval`、`no_prompt`、`no_goal_session`

没有“拦截”效果:任何情况下状态机都不会要求调用方挡住目标。`suggestLeave` 只是建议,用户可以继续使用。

## 时间推进 settle(rule, at)

每个事件处理前先 settle,把截至 `at` 已经发生的时间相关转移补上,按时间顺序产生效果。

设有进行中会话 `s`,`leaveEnd = s.leftAt + rule.graceLeaveSec * 1000`(未离开则为无穷大)。Android 策略(`ctx.closedGraceMs` 不为空)下改为 `leaveEnd = s.closedAt + ctx.closedGraceMs`(`closedAt` 为空,即没被收起,则为无穷大)。

只算实际使用的时间:离开期间会话暂停(目标询问不会弹出),回来时顺延(见 return 和 open)。离开超过宽限期才会让会话结束。结束时刻取离开的那一刻 `leftAt`(使用到那时为止),不是 `leaveEnd`,这样统计出来的使用时长里不含宽限期。

1. 已离开且 `leaveEnd <= at`:会话结束,`status=ended`,`endedAt=leftAt`,效果 `sessionEnded`。
2. 已离开但宽限期未结束:什么都不做,询问计时暂停。
3. 未离开,处理询问:
   - `awaitingAnswerSince` 为空且 `at >= nextCheckInAt`:置 `awaitingAnswerSince=at`,效果 `promptCheckIn`。
   - `awaitingAnswerSince` 不为空且 `at - awaitingAnswerSince >= 120000`:置 `awaitingAnswerSince=at`,效果 `promptCheckIn`(重复提醒)。

结束会话时同步清除运行态里的 `session`。

会话的同步元数据:创建时 `deviceId=ctx.deviceId`、`schemaVersion=1`、`deleted=false`、`updatedAt=at`;之后每次修改会话,`updatedAt` 都设为当次事件的 `at`。

## 事件处理

**open**:先 settle(保留它产生的效果)。然后:

- 有进行中会话 → 回到目标(同 return:清除 `leftAt` 并顺延),效果 `allow`
- 否则 → `gate`

**startGoal**:先 settle。检查顺序:

1. 有进行中会话 → `session_active`
2. 目标文本去首尾空白后长度小于 `GOAL_MIN_LENGTH` → `goal_too_short`
3. `intervalMin` 不在允许档位里 → `invalid_interval`

允许档位 = `CHECKIN_OPTIONS_MIN` 中不大于 `rule.checkInIntervalMin` 的值,加上 `rule.checkInIntervalMin` 本身,去重。

通过则创建会话:`startedAt=at`、`goalText` 为去空白后的文本、`checkInIntervalMin=intervalMin`、`nextCheckInAt=at+intervalMin*60000`、`status=active`、`checkIns=[]`,效果 `allow`。

**tick**:只做 settle。

**answer**:先 settle。没有进行中的会话,或 `awaitingAnswerSince` 为空 → `no_prompt`。否则在 `checkIns` 追加 `{ at, answer }`,清除 `awaitingAnswerSince`,然后:

- `done` 和 `giveUp`:`status=ended`,`endedAt=at`,效果 `sessionEnded`(两种回答记在 `checkIns` 里,会话状态不区分)
- `notYet`:统计 `checkIns` 末尾连续的 `notYet` 个数 `n`(含本次):
  - `n >= FORCE_END_NOT_DONE_COUNT`(10):强制结束会话,`status=ended`,`endedAt=at`,清除运行态里的 `session`,效果 `sessionEnded`(不再产生 `suggestLeave`)
  - 否则(`n < 10`):
    - 若 `n >= rule.maxNotDoneCount`:效果 `suggestLeave`,并把会话的 `checkInIntervalMin` 缩短为 `max(1, floor(当前间隔 / 2))`
    - 然后 `nextCheckInAt = at + 当前间隔 * 60000`

**finish**:先 settle。没有进行中的会话 → `no_goal_session`。否则不追加 `checkIns`(它不是对询问的回答),清除 `awaitingAnswerSince`,`status=ended`(`done` 和 `giveUp` 相同),`endedAt=at`,效果 `sessionEnded`。

**leave**:先 settle。有进行中会话且 `leftAt` 为空 → 设 `leftAt=at`。否则无变化。

Android 策略(`ctx.closedGraceMs` 不为空)下另外维护 `closedAt`,默认策略不读也不写它:

- 首次离开:`event.closed` 为真则 `closedAt=at`,否则为空
- 已离开再收到 `leave`:`event.closed` 与 `closedAt` 是否为空不一致时才更新。变为收起 → `closedAt=at`;变回后台 → 清除 `closedAt`,之后再次收起从头计。已经收起时重复上报不刷新起点
- `return`、会话结束时清除 `closedAt`

**return**:先 settle。有进行中会话且 `leftAt` 不为空 → 回来。设 `away = at - leftAt`:

- 清除 `leftAt`,`awayMs` 累加 `away`(统计用,见下)
- `nextCheckInAt += away`;若 `awaitingAnswerSince` 不为空,同样 `+= away`(重复提醒的计时也是暂停的)

否则无变化。

使用时长(统计用):`(endedAt ?? leftAt ?? at) - startedAt - (awayMs ?? 0)`,不小于 0。进行中且已离开的会话,算到离开的那一刻。

## 唤醒时间 nextWakeAt

取下列候选的最小值,没有候选返回空:

- 进行中会话:
  - 未离开:`awaitingAnswerSince` 为空取 `nextCheckInAt`,否则取 `awaitingAnswerSince + 120000`;已离开时暂停,不取它们
  - 已离开:`leftAt + graceLeaveSec * 1000`;Android 策略下是 `closedAt + closedGraceMs`,没被收起(在后台)时没有这个候选

调用方应在每次状态变化后重新计算并重设唤醒。

## 托管平台约定(iOS / 鸿蒙)

托管平台无法实时感知前台切换与离开,由系统托管用量计时(现有 Chrome / Android 行为不变):

- **不发 `leave` / `return`**:`graceLeaveSec` 不生效,设置界面隐藏。
- **`nextCheckInAt` 作墙钟兜底**:系统用量回调丢失或延迟时由 `tick`(或平台日程到期回调)补上;离开期间墙钟不暂停,与系统用量取较早者生效。
- **`usageDue { at }` 处理**:先执行 `settle(rule, at)`。若 settle 之后仍有进行中会话:`awaitingAnswerSince` 为空,置 `awaitingAnswerSince=at`、`updatedAt=at`,效果 `promptCheckIn`;若已在等待回答中则无变化(幂等)。
- **没有进行中会话**(空闲或迟到的重复回调):无变化,不产生 `rejected`。

## 离开与返回的判定(平台相关)

- Chrome:没有任何“在使用”的标签页的地址匹配该规则的目标 → `leave`;重新出现 → `return`。标签页“在使用”指:它是所在窗口的当前标签页并且该窗口有焦点(拿不到窗口焦点信息时按有焦点算),或者它正在发声(后台听音乐、看视频)。挂在后台、没有声音的标签页不算,所以切到别的标签页、切到别的窗口或别的应用都等同于离开,与 Android 的“前台才算使用”对齐。切换标签页、窗口焦点、开始或停止发声都要重新判定。
- Android:目标应用不在前台,或者屏幕熄灭、停在锁屏界面 → `leave`;回到前台且屏幕已解锁 → `return`(没有进行中会话时按 `open` 处理)。离开分两种,由引擎按“屏幕状态 + 最近的前台应用”判定,并通过 `leave.closed` 告诉状态机:
  - **收起**(`closed=true`):屏幕熄灭、停在锁屏界面,或前台是桌面(启动器)。Android 引擎设置 `closedGraceMs=3 分钟`,收起连续满 3 分钟没回来,会话结束(`status=ended`,使用时长不含离开的时间),并为它安排唤醒。
  - **后台**(`closed=false`):前台是别的应用,包括设置、拨号、本应用等其他受保护的应用。只暂停计时,没有结束时刻也不安排唤醒,不论多久回来都保留原会话、目标与下次询问的剩余时间。后台与收起之间切换时,收起的 3 分钟从最近一次变为收起的时刻重新计。
  - 回来(`return`)时离开时长记入 `awayMs`。进程重启后 `closedAt` 随运行态恢复,超时的会话在启动结算时结束。
  - 检测只看前台窗口,无法区分“按 Home 收起”和“在最近任务里划掉关闭”:两者之后前台都是桌面,按收起处理,3 分钟内没回来就结束。
  - `graceLeaveSec` 仅为跨端导入导出保留,Android 不读,编辑页不显示此选项。目标会话由用户完成或放弃结束;禁用/删除规则仍结束会话。其余默认状态机策略与共享测试向量保留原来的离开宽限行为。
- iOS / 鸿蒙:不发 `leave` / `return`,由系统用量回调或入口参数送入 `usageDue`

状态机不关心如何检测,只处理事件。
