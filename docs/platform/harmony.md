# 鸿蒙端方案

总览见 [README.md](README.md)。工程目录见 [`harmony/`](../../harmony/README.md)。

## 能力边界

| 适配层能力 | 实现方式 |
|--|--|
| 打开检测 | 不主动检测;空闲(没有进行中的目标会话)或等待回答时 `setAppsRestriction`,用户打开受控 App 见系统拦截页 |
| 守门界面 | 系统拦截页跳转按钮拉起本 App → Gate 页 |
| 定时 | 守护策略(目标会话 = 起止时间,到 `nextCheckInAt` 开始打断) + 守护扩展 `onStart` 写 inbox(应用被杀也能后台结算) + 入口 want 参数推断 `usageDue`。没有任何使用时长上限 |
| 后台提醒 | 守护扩展回调里尽力发通知,点击经 `wantAgent` 回到应用并打开询问页(通知可能丢,可靠性来自 inbox 与系统拦截页) |
| 强制拦截 | Screen Time Guard Kit |
| 本地存储 | 应用沙箱 JSON,先写临时文件再改名 |

**不要**走无障碍扩展:第三方 `AccessibilityExtensionAbility` 关键回调已废弃,公开 Accessibility Kit 不能读其他应用界面节点。

## 目录规划

```
harmony/
  build-profile.json5         # products: soft / guard
  AppScope/                   # app.json5 + 应用图标 / 名称
  core/                       # HAR(@focusgate/core):ArkTS 纯逻辑 + Hypium 本地单测
    src/main/ets/core/        #   Types / Constants / Fsm / Merge / Validate / Legacy(旧版本数据清理)
                              #   RuleActions(停止 / 删除 / 距下次询问秒数) / RuleDraft(规则校验) / Stats / Route(界面路由与页面数据)
    src/main/ets/guard/       #   GuardPlan / GuardWant / GuardInbox / GuardBinding / Enforcer / GuardKitEnforcer
    src/test/                 #   Hypium 本地单测(vectors/VectorData.ets 由脚本生成)
  entry/                      # UIAbility + ArkUI
    src/main/ets/entryability #   EntryAbility(onCreate / onNewWant 解析 want)
    src/main/ets/app/         #   AppController(命令 API、串行队列、路由、inbox 合并)
    src/main/ets/store/       #   StateStore(state.json)/ InboxStore(扩展与主进程共用的事件目录)
    src/main/ets/notify/      #   Notifier(通知 + wantAgent 回流参数)
    src/main/ets/lab/         #   LabService:真机实验场(仅 guard 显示入口)
    src/main/ets/pages/       #   Index(Navigation + Tabs)/ Lab / views/(RulesTab StatsTab SettingsTab RuleEditor GateView CheckInView Common)
    src/guard/                #   仅 guard:真实 Guard Kit 绑定 + 守护扩展 GuardExtension
  scripts/
    sync-vectors.py           # 把 docs/spec/test-vectors 同步成 core/src/test/vectors/VectorData.ets
    host-check/verify.sh      # 没有 DevEco 时的宿主机自检
    verify-hap.py             # 检查 HAP 的权限清单、编译源集与守护扩展声明
    device-smoke.sh           # 真机冒烟辅助:安装 / 启动 / 截图 / 点按 / 日志
  README.md
```

### SDK 版本门槛

按华为官方 API 参考页,Screen Time Guard Kit 并不是 5.0.0(12) 就有:

| 能力 | 起始版本 |
|--|--|
| `guardService` / `appPicker` 基础能力(授权、策略增删查启停、`setAppsRestriction`、选择应用) | 6.0.0(20) |
| `INCLUSIVE_DURATION_TYPE`(共享时长)、`INVALID_PARAM` 错误码 | 6.0.2(22) |
| `SYSCAP_UNSUPPORTED_DEVICE` 错误码、`requestUserAuth(context, appConfig)` | 6.1.1(24) |
| `startGuardStrategy(name, startDate)`、`queryGuardStrategyData` | 26.0.0 |

正式流程只用黑名单起止时间策略(6.0.0(20) 起就有);真机实验场还会试共享时长策略(6.0.2(22) 起),所以 `guard` 产物的 `compatibleSdkVersion` / `targetSdkVersion` 仍取 `6.0.2(22)`;`soft` 产物不碰该 Kit,保持 `5.0.0(12)`。

### 产物拆分(hvigor `products` + entry `targets`)

| 产物 | entry target | 拦截 | 权限 | 适用账号 |
|--|--|--|--|--|
| `soft` | `default`(只用 `src/main`) | 否,仅界面与本地状态 | 无 Guard ACL | 个人 / 企业 |
| `guard` | `guard`(`src/main` + `src/guard`) | 是 | `ohos.permission.MANAGE_SCREEN_TIME_GUARD` | 调试需含 ACL 的调试 Profile;发布资格另行申请 |

- 公共 `module.json5` 声明上述权限,以供 DevEco 自动签名读取并申请调试 ACL;根目录 `hvigorfile.ts` 使用 `setModuleJsonOpt` 仅在 `guard` product 保留权限,构建 `soft` / `default` 时移除。必须检查实际 HAP 的 `module.json`,不能依赖 `src/guard/module.json5` 自动覆盖,也不能只在构建时注入权限而期望签名工具自动获知。
- 两个 target 的差别只有一个文件:`entry/src/main/ets/enforcer/GuardBindingFactory.ets`(返回 `undefined` 的占位)被 `entry/src/guard/ets/enforcer/` 下的同路径同名文件覆盖(返回真实绑定)。这两个文件只依赖 `@focusgate/core` 与系统 Kit,不要互相用相对路径引用。
- **构建已验证**:guard target 显式设置 `source.sourceRoots=["./src/guard"]`,调用方通过 `entry/ets/enforcer/GuardBindingFactory` 导入。相对路径导入不会实现所需的变体选择。已使用 SDK 6.1.1(API 24) 编译两种 HAP,并用 `harmony/scripts/verify-hap.py` 检查工厂的编译源集与权限清单。

## core HAR

从 [extension/src/core](../../extension/src/core)(TypeScript)移植到 ArkTS:类型、FSM、合并、校验,外加守护策略规划(`GuardPlan`)、want 解析(`GuardWant`)和 `Enforcer`。

注意 ArkTS 约束更严(如避免 `any`,对象字面量需显式类型,`JSON.stringify` 不接受 `null` / `undefined`)。

- Hypium 本地单测(`core/src/test`)覆盖 `fsm.json` / `fsm-managed.json` / `merge.json` 全部向量、`validateImport`、`planGuard` / `diffStrategies` / `planOperations`、`resolveGuardWant`、旧版本数据清理(`dropLegacyData`)
- 向量以内联常量的形式放在 `core/src/test/vectors/VectorData.ets`,**不要手改**;改了 `docs/spec/test-vectors/*.json` 之后执行 `python3 harmony/scripts/sync-vectors.py` 重新生成(`--check` 只校验是否同步)
- **不需要**华为账号即可跑核心测试
- 接口注释:`参数: 含义`
- 合并时 `ios` / `harmony` 目标属于设备本地数据:远端规则胜出整条替换时,保留本机的 `harmony` token,丢弃远端携带的(见 [merge.md](../spec/merge.md))

## Enforcer

```ts
/**
 * isAvailable: 运行时探测系统能力是否可用(地区、隐私空间、分身、授权状态)
 * sync: 按当前规则与运行态同步系统拦截 / 策略,并清理已结束会话的历史策略
 * clear: 清除本应用写下的全部限制与策略
 */
interface Enforcer {
  isAvailable(): Promise<boolean>
  sync(state: AppState): Promise<void>
  clear(): Promise<void>
}
```

- `GuardKitEnforcer`:经 `GuardBinding` 调用 Screen Time Guard Kit。规划是纯逻辑:`planGuard` 由规则与运行态推出“期望的直接限制 + 期望的策略”,`diffStrategies` 与系统现状做差,`planOperations` 排出有序操作后依次执行。顺序为:删除定义变化的旧策略 → 添加新策略 → 启动全部期望策略 → 设置直接限制并显式解除已撤销的限制 → 删除不再需要的历史策略。这样会话开始 / 结束的切换里不会出现“既没有策略也没有限制”的空档,历史策略随 `sync()` 清理,不会触达 50 条上限(`1019000004`)。只处理带 `fg_` 前缀的策略,不动别的应用或用户自建的策略
- `GuardBinding`(`core/src/main/ets/guard/GuardBinding.ets`):对 Kit 的最小抽象,真实实现只存在于 guard 产物。绑定层把 `STRATEGY_ALREADY_EXECUTED`(`1019000007`)和 `NONEXISTENT_STRATEGY`(`1019000006`)当成功处理,添加遇到 `STRATEGY_NAME_ALREADY_EXIST`(`1019000005`)时改为更新
- `SoftEnforcer`:空操作,供界面与状态机联调及能力受限设备降级使用。`AppController.refreshEnforcer()` 在“有真实绑定 + 设备支持 + 用户已授权”时选 `GuardKitEnforcer`,否则退回 `SoftEnforcer`;授权状态变化后需再调一次

## 目标模型

- `startAppPicker` 获取 token → `GuardTarget{ kind: 'harmony', value: token }`
- token 不含包名 / 应用名,`label` 为空;统计按**规则名**展示
- 规则编辑页用系统半模态选择页展示可选应用

## 事件到系统能力

```mermaid
sequenceDiagram
  participant User
  participant System as 系统拦截页
  participant App as EntryAbility
  participant Kit as GuardKit
  participant FSM as core

  Note over Kit: 空闲时已 setAppsRestriction(黑名单)
  User->>System: 打开受控 App
  System->>App: 跳转 want(token, strategyNames, ...)
  App->>FSM: 若策略已触发先 usageDue,再 open
  App->>User: Gate 页
  App->>Kit: 摘掉访问限制;add/start 目标策略
  Note over Kit: 到了询问时刻策略生效,系统再拦截
  System->>App: 再次跳转
```

### 空闲

对规则 token 调用 `setAppsRestriction`(黑名单)。用户打开受控应用 → 系统拦截页。

### 从拦截页进入本 App

`EntryAbility.onCreate` / `onNewWant` 解析 `want.parameters`:

| 参数 | 含义 |
|--|--|
| `token` | 被管控应用 token |
| `strategyNames` | 当前生效的守护策略名列表 |
| `isSetAppsRestriction` | 是否含访问限制 |

处理(`resolveGuardWant`,纯逻辑,有单测):

1. 按 token 找到规则;找不到则忽略
2. 若 `strategyNames` 含该规则进行中会话的策略名(`fg_g_<会话ID>`)→ 视为系统已触发 → **先**送入 `usageDue`。本应用的主进程不会被系统后台唤醒(守护扩展进程会,见下文),所以从拦截页进入时才推进到询问阶段(见 `fsm-managed.json`)
3. **再**送入 `open`:会话已被 `usageDue` 推进到等待回答时,`open` 之后路由到询问页;没有会话走守门,会话进行中则放行

顺序不能反:先 `open` 会在会话还处于进行中时放行,再 `usageDue` 就晚了。

Gate / 询问只能在本应用页面完成(系统拦截页文案与样式不可自定义)。

### 会话进行中

Gate 选定后,`planGuard` 的规划:

| 阶段 | 直接限制(`setAppsRestriction` 黑名单) | 守护策略 |
|--|--|--|
| 空闲(没有进行中的会话) | 规则的全部 token | 无 |
| 目标会话进行中 | 摘掉 | 起止时间策略(`START_END_TIME_TYPE` + `BLOCKLIST_TYPE`),从 `nextCheckInAt` 对应的 `HH:mm` 起,到本轮放行开始前一分钟止,保证当前处于放行窗口,`repeat` 为空只执行一次 |
| 目标会话等待回答 | 全部 token | 无 |

- **没有使用时长上限**:目标会话进行中用户可以一直用,只在 `nextCheckInAt` 被打断问一句目标做完了没有;回答后重新规划策略。
- `setAppsRestriction` 不能用空名单代替解除。绑定层维护本应用管理过的目标集合(包括暂停/删除规则),先设置仍需限制的 token,再用 `releaseAppsRestriction` 显式解除已不需要的 token,每次最多 100 个。
- 策略名只允许字母、数字、下划线,长度 1~64:`fg_g_` + 会话 ID 去掉非字母数字字符。旧版本留下的 `fg_t_` / `fg_u_` 策略不再被识别为会话策略,但带 `fg_` 前缀,下一次 `sync()` 会当作多余的历史策略清理掉。
- 起止时间策略精度为分钟,目标询问的 `startDate` 精确启动(26.0.0 才有)暂不使用,改用上面的 `HH:mm` 窗口;到点的提醒由守护扩展发通知(见“后台结算与通知”)。
- 策略数量上限 50(超限返回 `1019000004`),历史策略随每次 `sync()` 清理。

## 后台结算与通知(守护扩展)

主进程不会被系统后台唤醒,但守护扩展 `TimeGuardExtensionAbility`(只在 `guard` 产物声明)会:策略生效 / 结束时系统拉起独立进程 `…:screenTimeGuard` 回调 `onStart` / `onStop`。实现按实验结论(见下文 E1~E6):

```mermaid
sequenceDiagram
  participant Sys as 系统
  participant Ext as 守护扩展进程
  participant Inbox as filesDir/inbox
  participant App as 主进程 AppController
  Sys->>Ext: onStart(strategyName)(窗口开始)
  Ext->>Ext: 发起通知(不 await)
  Ext->>Inbox: 同步追加 <time13>_<kind>_<nonce>.json
  Note over Ext: 进程约 30 ms 后被回收
  App->>Inbox: 启动 / 收到 want / 前台每秒 readAll
  App->>App: inboxToEvents → usageDue(at) / 授权变更 → 刷新 Enforcer
  App->>Inbox: 处理完逐个删除
```

- **单写者**:扩展只追加新文件,主进程读取并删除,不会改同一个文件。文件名带 13 位时间戳、事件类型和随机后缀。
- **时序约束**:扩展进程在回调开始后约 30 ms 被回收,所以先发起通知(不 await),**在第一个 `await` 之前同步写 inbox**,最后才 await 通知。通知只是尽力而为。
- **事件解析**(`GuardInbox`,纯逻辑):`start` 事件的策略名匹配本应用进行中会话的 `fg_g_` 名称才转成 `usageDue(at)`;其余(实验场 `lab_` 前缀、已结束会话的旧策略、旧版本的 `fg_t_` / `fg_u_`、`onStop`)忽略。送入状态机是幂等的,重复合并不会重复结算。授权变更(授予 / 撤销)事件触发 `refreshEnforcer`:撤销后退回 `SoftEnforcer`,重新授予后恢复 `GuardKitEnforcer`。
- **通知**:扩展读 `inbox/notify.flag`(主进程在设置变化时写)决定是否发;标题 / 正文随系统语言取自 `string.json`。点击经 `wantAgent` 拉起 `EntryAbility`,`want.parameters` 带 `fgAction`(`checkIn`)、`fgRuleId`、`fgStrategy`;`onNewWant` → `AppController.handleWant` → `routeFromNotice` 找到规则与页面,经 `AppStorage` 的路由序号通知界面打开询问页。`reminderAgentManager` 不可用(需云侧开通),因此没有"到点必响"的提醒。
- **目标询问**:`fg_g_` 起止窗口在 `nextCheckInAt` 触发扩展,到点发"确认一下进度"通知;本应用回到前台时 `tick` 同样会把会话推进到询问阶段。

## 界面

`pages/Index` 是唯一的入口页:`Navigation`(Stack 模式,隐藏系统标题栏)承载底部 `Tabs`(规则 / 统计 / 设置),规则编辑、守门、目标询问是压在上面的 `NavDestination`。页面文案全部走 `$r('app.string.*')`,`base` / `zh_CN` / `en_US` 三套资源键一致。

| 页面 | 作用 | 数据来源 |
|--|--|--|
| 规则页 `RulesTab` | 每条规则一张卡片:阶段徽标、已选应用数、目标文字、距下次回看的倒计时、开始 / 回答 / 完成 / 放下 / 编辑 / 停止;未授权时顶部提示条 | `AppController.phaseOfRule` / `secondsToCheckIn` |
| 规则编辑 `RuleEditor` | 选应用(系统半模态,会话进行中禁用)、回看间隔上限;「更多设置」里有名称、连续"还没"次数与启用;保存走 `validateRuleDraft`,冲突提示占用方规则名;删除有二次确认 | `ruleCopy` / `saveRule` / `pickTokens` |
| 守门 `GateView` | 写目标 + 选回看间隔,今天已开几次几分钟;系统拦截页拉起时完成后 `terminateSelf` | `gateInfo` / `startGoal` |
| 询问 `CheckInView` | 已完成 / 还没 / 放下;连续"还没"达到阈值时建议放下;现在没有等待回答的询问则只提示 | `answer` / `finish` |
| 统计 `StatsTab` | 今天 / 7 天 / 30 天:打开次数、花费时间、每日柱状图、按规则分组(鸿蒙拿不到应用名,所以按规则名)、最近 20 次会话 | `totalsOf` / `dailyBuckets` / `perRuleTotals` |
| 设置 `SettingsTab` | 系统守护状态与授权、通知开关(含系统通知权限申请)、语言说明、能力边界、诊断日志(大小 / 导出 / 清空,见“诊断日志”)、开发者区(只在 `guard` 产物显示,入口是真机实验场) | `AppController.enforcerKind` / `setNotificationsEnabled` |

- **状态刷新**:`AppController` 所有改动完成后 `touch()`,递增 `AppStorage` 的 `fgRev`;各页用 `@StorageProp('fgRev') @Watch` 重新读取。`Index` 前台每秒 `settleDue()`(合并 inbox + 补 `tick`)后再 `touch()` 刷新倒计时。规则卡片的 `ForEach` key 不含秒数,倒计时单独存在 `Record` 里,避免每秒销毁重建卡片而吞掉点击。
- **路由**:`openRule` → `routeAfterOpen` 决定页面(守门 / 询问 / 已放行)。系统拦截页或通知拉起时 `handleWant` 把 `PendingRoute{target, fromSystem}` 放进控制器并递增 `fgRouteSeq`,`Index` 的 `@Watch` 取走后清栈并压入页面;冷启动时路由可能早于页面创建,`aboutToAppear` 也会取一次。
- **ArkUI 约束**(踩过的坑):自定义组件成员不能叫 `enabled` / `tabIndex` 这类与 `CustomComponent` 同名的属性;自定义组件不能叫 `Stepper`(与内置组件冲突);会随父组件变化的成员必须用 `@Prop`,否则只在创建时赋值一次(`Chip.selected`、`NumberStepper.value`);`ForEach` 的 key 不变则条目不会重建。
- **没有实现**:导出 / 导入(`ExportPayload` 校验逻辑在 core 里有,但界面没有入口);自定义拦截页(系统托管)。

## 诊断日志

排查"为什么这时弹了拦截 / 会话为什么没了 / 扩展有没有回调"靠它。设计与 Android 端对应(接口 + 空实现默认 + 文件轮转 + 镜像到系统日志),按鸿蒙的进程模型做了调整。

- **结构**:`core/log` 是纯逻辑——`Logger` 接口与 `NOOP_LOGGER`(所有可选日志参数的默认值)、`FileLogger`(按字节轮转,文件操作经 `LogFs` 抽象,宿主机用内存实现测试)、`LogFormat`(行格式、按时间合并多文件)、`LogDescribe`(事件 / 效果 / 会话转成一行文字)。`entry/log/AppLog` 是真机实现:写沙箱文件并同步镜像到 hilog。日志绝不抛异常,写失败只记到 `FileLogger.lastError`。
- **两个进程分文件**:主进程写 `filesDir/logs/focusgate*.log`,守护扩展进程写 `ext*.log`,不会两个进程写同一个文件;导出时按时间合并。轮转 1 MB × 3 个文件(`.log` → `.1.log` → `.2.log`)。写入是**同步**的(`OpenMode.APPEND`,不 `fsync`):扩展回调后只有约 30 ms,不能依赖异步队列;写进内核后进程被杀也不会丢。
- **行格式**:`2026-12-18 14:05:09.123 I/app[a3f9] 消息`。方括号是进程实例号(每次进程启动随机生成),看到它变了就是进程重启过。hilog 镜像带 `%{public}`(否则内容会被系统打码成 `<private>`),标签主进程 `FocusGate`、扩展 `FocusGateExt`。
- **不记录**:目标文字(只记长度);应用 token 只留前 6 位和长度。

| 标签 | 内容 |
|--|--|
| `app` | 进程启动标记(角色、实例号、机型、系统、时区)、初始化时的状态摘要、每次状态机转移 `step rule= ev= by= phase=a→b effects= session=`、`session END reason= by=`、规则保存 / 停止 / 删除、`want` 参数与解析结果(命中哪条规则、匹配到哪个策略、送了哪些事件、最终路由)、`inbox` 读到什么与迟到多久、前台 `tick` 到期 |
| `ability` | `onCreate` 的 `launchReason` 与 **`lastExit`(上一个进程为什么退出:`NORMAL` / `JS_ERROR` / `CPP_CRASH` / `APP_FREEZE` ...)**、`onNewWant`、前后台切换、销毁 |
| `enforcer` | 每次同步系统限制:期望的直接限制个数与目标策略、系统现有策略、将要执行的操作序列(`addStrategy(名[startEnd 起~止 blocklist tokens=n])` / `setBlockedApps(n=…)` ...)、失败的那一步、耗时 |
| `store` / `inbox` | `state.json` 不存在 / 不合法(原文件改名保留为 `state.json.corrupt`,不再被下一次保存静默覆盖)、丢弃旧版本会话数、损坏的 inbox 事件被删除 |
| `ext` | 扩展进程每次回调(`start` / `stop` / `authOn` / `authOff` + 策略名)、inbox 写入耗时、通知是否发起 / 为什么没发 / 是否真发出(进程可能先被回收,这条不一定写得出来) |

**怎么取**:`harmony/scripts/device-smoke.sh applog [过滤正则]`(`hdc file recv` 拉沙箱目录,两个进程按时间合并,只有 debug 签名的包能读沙箱);`applog-clear` 清空。不拉文件也可以直接 `hilog -x | grep FocusGate`。设置页「诊断日志」卡片可导出(系统文件选择器保存为 `attention-log-<时间>.txt`)与清空。

**排查模板**:
- *会话为什么结束*:搜 `session END`,看 `reason`:`answer_done` / `answer_giveUp`(询问页回答)、`finish_*`(主动结束)、`user_stop`(规则页停止)、`rule_disabled`(保存时停用)、`rule_delete`。鸿蒙端没有"离开超时"这条路径——托管平台不产生 leave / return 事件,会话只会被用户操作结束。
- *为什么这时被拦截 / 没被拦截*:看拦截前最近一条 `sync 期望 blocked=N`:`N>0` 说明当时对所选应用施加了直接限制(空闲或等待回答);进行中的目标会话 `blocked=0` 且有 `fg_g_*` 起止策略。再看 `want 解析` 里的 `matched=` 与 `events=`。
- *后台打断有没有送达*:`ext.log` 里有 `callback start`,主进程下一次启动 / 回前台时 `inbox 读到 … late=` 给出这条事件隔了多久才被结算,随后的 `step … ev=usageDue … by=inbox` 是结算本身。
- *状态怎么丢了*:看 `ability` 的 `lastExit` 与 `store` 的 `state.json 不合法`。

## 已知限制与应对

| 限制 | 说明与应对 |
|--|--|
| ACL 与签名 | 本机已通过 DevEco 自动签名获得含守护 ACL 的 debug Profile,并成功安装 `guard` 到 nova 14 Ultra。正式发布资格仍按官方受限权限流程申请 |
| debug Profile 14 天过期 | 自动签名生成的 debug Profile 有效期只有 14 天(`not-after` 到期后命令行签名报 `The certificate has expired`)。过期后在 DevEco 里重新执行"自动签名"(设备连着、已登录华为账号),再把 `build-profile.json5` 里生成的 `signingConfigs` 移到 `signing-config.local.json`(见 `harmony/README.md`) |
| 设备 / 地区 / 空间 | 仅中国境内 Phone / Tablet 主空间,不支持分身与隐私空间;运行时探测不可用或授权撤回时自动降级到 `SoftEnforcer` 并提示 |
| 拦截 UI | 系统托管,不可自定义 |
| 策略数量上限 50 | `sync()` 主动删除已结束会话的策略,避免累计触发 `1019000004` |
| SDK 版本 | `guard` 需要 6.0.2(22),见上文“SDK 版本门槛”;更低版本的系统只能用 `soft` |

## 尚未验证的假设

下面这些运行时语义仍未在真机验证:

1. 起止时间策略的 `repeat: []` 只执行一次,限制窗口结束点设在本轮放行开始前一分钟,避免跨日窗口提前限制。截止时刻在午夜附近、系统触发策略是否立即打断**全屏视频**仍需实机覆盖。后台策略窗口最长不足 24 小时;若过期后一直不回本 App,窗口结束会解除策略限制,下次进入本 App 再恢复直接限制。
2. `stopGuardStrategy` 是否同 `removeGuardStrategy` 一样触发扩展的 `onStop`(只验证了删除;`GuardKitEnforcer` 现在只用删除,不依赖 stop)。
3. 移除限定时长之后的整条链路已用 DevEco 重新编译(`soft` / `guard`),真机上走通了"开始目标会话 → 后台扩展回调 → 主进程结算 → 停止"(见“已在真机验证”的诊断日志一条);询问页的回答、通知点击、全屏视频打断等其余分支还没按“真机清单”回归。
4. 英文界面只检查了三套资源的键与占位符一致,没有切到英文系统实际看过;`soft` 产物只做了编译与 HAP 校验,未签名无法装机(逻辑与 `guard` 共用同一份界面和状态机)。
5. 主进程被杀后通过**通知点击**冷启动、直接进入询问页的路径;冷启动经系统拦截页进入 Gate 已验证,通知点击只验证了应用在后台存活的情况。
6. `reminderAgentManager`(到点必响的提醒)需要云侧开通,当前账号不可用;通知只能尽力而为。
7. 诊断日志里扩展发起的通知(`notify=requested`)是否真的显示在通知栏没有核对(日志只能证明请求已发出);`lastExit` 只见过 `NORMAL(2)`,崩溃 / 卡死类取值没有制造过。

### 已在真机验证

下面的记录是在移除限定时长之前做的,涉及限时、按使用量计时、冷静期、紧急解锁的条目对应的功能已不存在,这里只保留仍然适用的部分;移除后的版本需要按“真机清单”重新回归。

nova 14 Ultra(MRT-AL10,HarmonyOS 7.0.0,API 26),`guard` 签名包:

- 授权状态检查、系统应用选择页(含已选列表)、用户在选择页取消(错误码 `1019000003`,界面不再提示同步异常)。
- 到期拦截:被限制的 Edge / 贝壳启动后出现系统“应用已禁用”拦截页,按钮为“前往 FocusGate”与“返回桌面”;点“前往 FocusGate”后 `EntryAbility` 收到的 `want.parameters` 含 `token`(8 位字符串)与 `isSetAppsRestriction`,调用方为 `com.huawei.hmos.parentcontrol` 的 `TimeOutAbility`;策略触发的拦截页另含 `strategyNames`。
- `getUserAuthStatus` 在日志里会紧跟一行 `ReleaseAppsRestriction Start`,是系统 SDK 自身的日志,不代表应用在解除限制。
- **完整界面**(规则 / 统计 / 设置 + 规则编辑 / 守门 / 询问):新建规则(名称、系统选应用、保存)、编辑(步进器与选项即时更新)、删除二次确认、停止并解除限制、启用;规则页卡片的阶段徽标、倒计时每秒更新;统计页汇总 / 柱状图 / 按规则 / 最近会话;设置页守护状态、通知开关。
- **守门**:从规则页或系统拦截页进入;冷启动(先 `aa force-stop` 应用)后点 Edge 的拦截页“前往 FocusGate”,直接落在该规则的 Gate;目标为空时提示“目标有点笼统”;带目标会话能开始。**放行后 `terminateSelf()` 回到桌面**,不会自动回到被限制的应用,用户需要再点开它。
- **目标询问**:带目标会话在 `nextCheckInAt` 到点时,应用在后台(主进程存活)收到“确认一下进度”通知;点击通知进入询问页并显示“连续 1 次没完成,再 2 次会建议你放下”;回答“已完成”后会话结束并 `terminateSelf` 回桌面。应用在前台时也能从卡片进入询问页。
- **后台结算**:应用在后台时,额度用尽 / 窗口开始由扩展写 inbox,再次打开时已结算,前台每秒合并 inbox 不会重复结算(见 E1~E6)。
- **诊断日志**(移除限定时长之后的版本,2026-12-18,OpenHarmony 7.0.0.111):`OpenMode.APPEND` 追加写与 `statSync` 在沙箱里正常;**主进程被 `aa force-stop` 杀掉后**,5 分钟目标会话的起止策略仍在 14:19:00.252 准时回调扩展,`callback start` / `inbox 已写入 start +3ms` 三行日志与 inbox 文件在同一次回调里全部落盘;11 秒后冷启动主进程,日志依次是 `inbox 读到 1 条: start(fg_g_…) late=11s` → `step … ev=usageDue … by=inbox phase=goalSession→checkIn` → `sync 期望 blocked=2 … removeStrategy(fg_g_…)`,随后 `stop` 回调也被读到(`late=0s`);规则页卡片与日志一致("等待你确认目标进度")。点"停止并解除限制"记 `session END reason=user_stop … used=5m04s`。hilog 镜像全部是明文(没有 `<private>`);目标文字在应用日志与 hilog 中均为 0 次出现(只记 `goalLen`);设置页卡片显示大小、「导出日志」经系统文件选择器保存为 `attention-log-<时间>.txt`(2508 B,与卡片显示的 2.4 KB 一致,首尾行与应用日志相符,不含目标文字)、「清空日志」后只剩 `===== 日志已清空 =====` 一行;`launchParam.lastExitReason` 有值(`NORMAL(2)`);旧版本升级丢弃了 12 条限定时长会话,并记在 `store` 日志里。

构建层已验证:两个 target 的实际源码选择、HAP 权限清单、`extensionAbilities` 与入口 ArkUI 编译通过;`modelVersion=5.0.0` 与当前 DevEco 工具链兼容。核心测试(137 项,移除限定时长之后的数量)已通过宿主机 shim 运行。

### 守护扩展与系统行为实验(实验场 E1~E6)

`TimeGuardExtensionAbility` 只在 `guard` 产物里声明(根 `hvigorfile.ts` 注入 `extensionAbilities`,`type: screenTimeGuard`,action `action.ohos.timeGuard.listener`)。实验用 `pages/Lab.ets`(仅 guard 产物显示入口)创建 `lab_` 前缀的策略,结果如下:

| 编号 | 结论 |
|--|--|
| E1 inbox 互通 | ✅ 扩展与主进程共用 `filesDir`(都是 `/data/storage/el2/base/haps/entry/files`),扩展写入 `inbox/` 的文件主进程能直接读到;应用重装后 inbox 与策略都保留 |
| E2 应用被杀后 | ✅ 先 `aa force-stop` 杀掉应用,起止窗口在起点分钟的 `:00` 秒,系统拉起独立进程 `app.focusgate.harmony:screenTimeGuard` 并回调 `onStart`;窗口生效期间启动被限制的应用出现拦截页。**主进程不会被唤醒,但扩展会** |
| E3 扩展里发通知 | ✅ 可以发,点击经 `wantAgent` 拉起 `EntryAbility`(singleton 走 `onNewWant`),`want.parameters` 含自定义的 `fgAction` / `fgRuleId` 与 `launchReasonMessage: ReasonMessage_Notification`。**但扩展进程在回调开始后约 30 ms 就被回收**(`onProcessDied`),即使 `onStart` 返回的 Promise 还没结束:先 `await` 通知再写文件,文件没写成;先同步写文件再发通知,通知丢了 1 次;**先发起通知(不 await)、再同步写 inbox、最后才 await**,3 次全部成功。所以事件必须在第一个 `await` 之前同步写入,通知只能尽力而为。`reminderAgentManager` 不可用(`1700002`,日志 `VerifyCloudCapability failed ... reminder_capability`、`limit[0]`,需要云侧开通) |
| E4 按使用量计时 | ✅ `INCLUSIVE_DURATION_TYPE` + 许可清单(所选应用)+ 1 分钟额度:创建后其他应用(设置、相机、日历)不受影响;所选应用只累计前台使用时间,离开即暂停(墙钟已过 105 秒仍可打开);累计约 76 秒前台使用后,前台中的所选应用被打断出现拦截页,此后只限制所选应用,其他应用仍可打开。**`onStart` 在额度用尽的那一刻触发**(不是策略启动时),可作为精确的"用量已到"时间戳。拦截页 `want` 的 `strategyNames` 含该策略名。26.0.0 才有的 `queryGuardStrategyData`(剩余时间)在 API 24 SDK 里无法编译,剩余时间只能估算 |
| E5 删除 / 结束 | ✅ 对生效中的策略 `removeGuardStrategy`(起止窗口与共享时长都测过)会触发 `onStop`,所以扩展回调必须与主进程状态结合、保持幂等;窗口自然结束时 `onStop` 在结束时刻所在分钟的下一分钟 `:00` 触发(起止时刻的结束分钟是包含的,`22:28~22:30` 实际限制 3 分钟);起止同一分钟(如 `22:41~22:41`)被判为无效(`401 strategyInfo is invalid`) |
| E6 拦截页 want | ✅ 策略触发的拦截页,`want.parameters` 含 `token`、`strategyNames`(如 `["lab_se_964966"]`)和 `isSetAppsRestriction: false`;直接限制触发的拦截页没有 `strategyNames`。`hdc shell aa start` 启动被限制应用同样会出现拦截页(但命令行返回 `10106105 The target application is under control`) |

对实现的影响:

- 后台结算靠扩展写 inbox:`onStart` 事件(起止策略 = 到达截止时刻 / 打断时刻;共享时长 = 额度用尽)同步落盘,主进程启动、回前台或收到 want 时合并成 `usageDue`,不再只能等用户打开受控应用。
- 通知是尽力而为的增强,不能承诺必达;可靠性来自系统拦截页 + inbox 结算。
- 共享时长策略(`INCLUSIVE_DURATION` + 许可清单)的语义已摸清(E4),但限定时长功能已经移除,正式流程不再使用它;实验场保留这个实验,方便以后重新摸底系统行为。

## 本机自检

没有 DevEco 时,在仓库根目录执行(需要先在 `extension/` 下 `npm ci`):

```
bash harmony/scripts/host-check/verify.sh
```

依次做:向量副本同步检查 → `core` 的 `tsc --strict` + 全部 Hypium 单测(用兼容 shim 跑,目前 154 项)→ `entry` 的 soft / guard 变体 `tsc --strict`(不含顶层 `pages`,ArkUI 声明式语法只能靠 hvigor 编译检查)→ 守护绑定集成测试(用 Kit mock 跑 start / stop / delete / restart / 解除限制的批量与回退)→ 诊断日志端到端(真实 `AppController` / `AppLog` / 守护扩展,Kit 换成 `kit-stubs.ts`,`fileIo` 映射到真实文件;分三个独立进程复现"主进程建会话 → 扩展回调 → 主进程重启结算",检查合并日志的内容、顺序与脱敏;加环境变量 `FG_E2E_PRINT=1` 可打印合并后的日志)。它只能抓逻辑与类型自洽问题,**不能**代替 DevEco 编译(ArkTS 比 `tsc --strict` 更严,例如只能 `throw` 出 `Error` 类型)、`hvigor test` 和真机验证。在 DevEco 里则对 `core` 模块直接运行 `src/test` 下的 Hypium 用例。

### 编译与 HAP 校验

```bash
cd harmony
hvigorw --mode module -p product=soft  -p module=entry@default -p buildMode=debug assembleHap --no-daemon --type-check
hvigorw --mode module -p product=guard -p module=entry@guard   -p buildMode=debug assembleHap --no-daemon --type-check
python3 scripts/verify-hap.py soft  entry/build/soft/outputs/default/entry-default-unsigned.hap
python3 scripts/verify-hap.py guard entry/build/guard/outputs/guard/entry-guard-signed.hap   # 未签名环境用 -unsigned.hap
```

`verify-hap.py` 检查:`soft` 不含守护权限与 `src/guard` 源码、也没有守护扩展;`guard` 含 `MANAGE_SCREEN_TIME_GUARD`、`src/guard` 的工厂实现与 `screenTimeGuard` 扩展声明。

### 真机清单

用 `harmony/scripts/device-smoke.sh`(`DEVICE=<序列号>`;截图走 `uitest screenCap`,`snapshot_display` 会返回过期画面)装机、启动、截图、点按。每次改动界面或 Enforcer 后建议至少走一遍:

1. 安装 `guard` 签名包并 `launch`,规则页正常、未授权时有提示条与授权入口。
2. 新建规则 → 选应用 → 保存;再编辑改回看间隔,保存后卡片信息更新。
3. 从规则页点“开始”进入 Gate:写目标、选回看间隔后能开始;目标为空有提示。
4. 被限制的应用:冷启动(`stop` 后)点开 → 系统拦截页 → “前往 FocusGate” → 落在该规则 Gate。
5. 带目标会话:开始后在所选应用里使用,到回看时间被系统打断 → 拦截页 → “前往 FocusGate” → 询问页。
6. 旧版本升级:装着旧版本数据(含限定时长会话)直接升级,应用能启动,旧会话被丢弃,旧规则变成普通规则。
7. 带目标会话:后台等到回看时间 → 收到通知 → 点击进入询问页 → 回答。
8. 统计页有数据;设置页通知开关、授权状态正确。
9. 删除规则后 `aa start` 对应应用不再被拦截。
10. 诊断日志:`device-smoke.sh applog` 能拉到主进程日志;扩展触发过一次后 `ext.log` 里有 `callback start`,两个进程的行按时间合并;设置页「诊断日志」能导出(系统文件选择器)与清空;所有 hilog 行是明文(不是 `<private>`)。(2026-12-18 已逐项走过)

## 可选增强(上架后)

- **实况窗(Live View Kit)**:可用 `TIMER` 场景在状态栏胶囊与锁屏展示倒计时,但正式权限需在 AppGallery Connect 申请且要求应用已上架、月活 ≥ 1000(限工具类、端侧创建、单次 ≤ 8 小时、中国境内手机/平板),仅作为上架后的可选体验增强,不作为第一阶段 `soft` / `guard` 的替代角标。

## 里程碑

1. ✅ `core` HAR + 全部测试向量通过(宿主机用兼容 shim 跑过,DevEco 里的 Hypium 尚未跑过)。另有 `GuardInbox` / `RuleDraft` / `Stats` / `Route` / `Legacy` / 策略规划的单测。
2. ✅ 工程骨架、`EntryAbility`、`AppController`(命令 API、串行队列、路由)、状态持久化、`soft` / `guard` 两个 target、`GuardKitEnforcer` 与真实绑定、守护扩展(inbox + 通知)。
3. ✅ 完整界面:规则 / 统计 / 设置 + 规则编辑 / 守门 / 询问,中英文资源。移除限定时长之前 `soft` / `guard` 均已编译,`guard` 已在真机逐项走过(见“已在真机验证”);移除之后待重新编译与回归。导出 / 导入不做。
4. ✅ 已验证 DevEco 自动签名调试通道、Profile 守护 ACL 和 `guard` 真机安装;后台结算与通知回流已验证,全屏视频打断、通知冷启动与英文界面待验证(见上文“尚未验证的假设”);正式发布时另按官方受限 ACL 申请流程处理。参考[守护服务调试 FAQ](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/faqs-screentimeguard-1/)与[自动签名](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-signing-auto/)。
5. 补完待验证项 → 视情况上架
