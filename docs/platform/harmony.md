# 鸿蒙端方案

总览见 [README.md](README.md)。工程目录见 [`harmony/`](../../harmony/README.md)。

## 能力边界

| 适配层能力 | 实现方式 |
|--|--|
| 打开检测 | 不主动检测;空闲 / 锁定时 `setAppsRestriction`,用户打开受控 App 见系统拦截页 |
| 守门界面 | 系统拦截页跳转按钮拉起本 App → Gate 页 |
| 定时 / 用量 | 守护策略(共享时长 / 总时长 / 起止时间) + 入口 want 参数推断 `usageDue` |
| 强制拦截 | Screen Time Guard Kit |
| 本地存储 | 应用沙箱 JSON,先写临时文件再改名 |

**不要**走无障碍扩展:第三方 `AccessibilityExtensionAbility` 关键回调已废弃,公开 Accessibility Kit 不能读其他应用界面节点。

## 目录规划

```
harmony/
  build-profile.json5         # products: soft / guard
  AppScope/                   # app.json5 + 应用图标 / 名称
  core/                       # HAR(@focusgate/core):ArkTS 纯逻辑 + Hypium 本地单测
    src/main/ets/core/        #   Types / Constants / Fsm / Merge / Validate
    src/main/ets/guard/       #   GuardPlan / GuardWant / GuardBinding / Enforcer / GuardKitEnforcer
    src/test/                 #   Hypium 本地单测(vectors/VectorData.ets 由脚本生成)
  entry/                      # UIAbility + ArkUI
    src/main/                 #   soft 与 guard 共用:EntryAbility / AppController / StateStore / 界面
    src/guard/                #   仅 guard:module.json5(权限)+ 真实 Guard Kit 绑定
  scripts/
    sync-vectors.py           # 把 docs/spec/test-vectors 同步成 core/src/test/vectors/VectorData.ets
    host-check/verify.sh      # 没有 DevEco 时的宿主机自检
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

本方案的时间控制会话依赖共享时长策略,所以 `guard` 产物的 `compatibleSdkVersion` / `targetSdkVersion` 取 `6.0.2(22)`;`soft` 产物不碰该 Kit,保持 `5.0.0(12)`。

### 产物拆分(hvigor `products` + entry `targets`)

| 产物 | entry target | 拦截 | 权限 | 适用账号 |
|--|--|--|--|--|
| `soft` | `default`(只用 `src/main`) | 否,仅界面与本地状态 | 无 Guard ACL | 个人 / 企业 |
| `guard` | `guard`(`src/main` + `src/guard`) | 是 | `ohos.permission.MANAGE_SCREEN_TIME_GUARD` | 企业(ACL 已批) |

- `soft` 的 `module.json5` **不**声明上述权限,避免无 ACL 时签名失败;权限只写在 `src/guard/module.json5`。
- 两个 target 的差别只有一个文件:`entry/src/main/ets/enforcer/GuardBindingFactory.ets`(返回 `undefined` 的占位)被 `entry/src/guard/ets/enforcer/` 下的同路径同名文件覆盖(返回真实绑定)。这两个文件只依赖 `@focusgate/core` 与系统 Kit,不要互相用相对路径引用。
- **未验证**:target 源集“同路径文件覆盖 main”的合并行为按 hvigor 多目标构建的约定编写,没有在 DevEco 里实际构建过。

## core HAR

从 [extension/src/core](../../extension/src/core)(TypeScript)移植到 ArkTS:类型、FSM、合并、校验,外加守护策略规划(`GuardPlan`)、want 解析(`GuardWant`)和 `Enforcer`。

注意 ArkTS 约束更严(如避免 `any`,对象字面量需显式类型,`JSON.stringify` 不接受 `null` / `undefined`)。

- Hypium 本地单测(`core/src/test`)覆盖 `fsm.json` / `fsm-managed.json` / `merge.json` 全部向量、`validateImport`、`planGuard` / `diffStrategies` / `planOperations`、`resolveGuardWant`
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

- `GuardKitEnforcer`:经 `GuardBinding` 调用 Screen Time Guard Kit。规划是纯逻辑:`planGuard` 由规则与运行态推出“期望的直接限制 + 期望的策略”,`diffStrategies` 与系统现状做差,`planOperations` 排出有序操作后依次执行。顺序为:删除定义变化的旧策略 → 添加新策略 → 启动全部期望策略 → 覆盖式设置直接限制 → 删除不再需要的历史策略。这样会话开始 / 结束的切换里不会出现“既没有策略也没有限制”的空档,历史策略随 `sync()` 清理,不会触达 50 条上限(`1019000004`)。只处理带 `fg_` 前缀的策略,不动别的应用或用户自建的策略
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

  Note over Kit: 空闲或锁定时已 setAppsRestriction(全局覆盖式)
  User->>System: 打开受控 App
  System->>App: 跳转 want(token, strategyNames, ...)
  App->>FSM: 若策略已触发先 usageDue,再 open
  App->>User: Gate 页
  App->>Kit: 摘掉访问限制;按模式 add/start 策略
  Note over Kit: 时长用尽或预约策略生效后系统再拦截
  System->>App: 再次跳转
```

### 空闲 / 锁定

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
2. 若 `strategyNames` 含该规则进行中会话的策略名(`fg_t_<会话ID>` / `fg_g_<会话ID>`)→ 视为系统已触发 → **先**送入 `usageDue`。由于系统不主动后台唤醒本应用,时间控制会话延迟结算时,FSM 以 `min(wantAt, deadlineAt)` 作为 `endedAt` 上界并据此计算 `lockedUntil`,避免用户几小时后切回时被延迟误锁(见 `fsm-managed.json`)
3. **再**送入 `open`:会话已被 `usageDue` 结束时,`open` 看到的是锁定期,走 `block`;否则正常守门 / 放行

顺序不能反:先 `open` 会在会话还处于进行中时放行,再 `usageDue` 就晚了。

Gate / 询问只能在本应用页面完成(系统拦截页文案与样式不可自定义)。

### 会话进行中

Gate 选定后,`planGuard` 的规划:

| 阶段 | 直接限制(`setAppsRestriction` 黑名单) | 守护策略 |
|--|--|--|
| 空闲 / 锁定中 | 规则的全部 token | 无 |
| 时间控制会话进行中 | 摘掉 | 共享时长策略(`INCLUSIVE_DURATION_TYPE` + `TRUSTLIST_TYPE`),额度 = 剩余分钟(向上取整,1~1440),用尽后系统限制 |
| 时间控制会话已到期、尚未结算 | 全部 token(等回到本应用由 `usageDue` / `tick` 结算) | 无 |
| 目标会话进行中 | 摘掉 | 起止时间策略(`START_END_TIME_TYPE` + `BLOCKLIST_TYPE`),从 `nextCheckInAt` 对应的 `HH:mm` 起,到前一分钟止(次日),`repeat` 为空只执行一次 |
| 目标会话等待回答 | 全部 token | 无 |

- **锁定不再单独建 `TOTAL_DURATION_TYPE` 策略**:会话结束后规则回到“无进行中会话”,直接限制自然恢复,锁定期内 `open` 由状态机 `block`。这样不依赖 `TOTAL_DURATION_TYPE` 的语义,也不会因为锁定期长短占用策略名额。
- 直接限制是**全局覆盖式**的:`setAppsRestriction` 后一次调用覆盖前一次,空黑名单表示不限制任何应用。所以 `planGuard` 总是给出“所有需要限制的规则的 token 并集”,一次性设置;单个 `AppInfo` 最多 100 个 token,超出的截断并标记 `truncated`。
- 策略名只允许字母、数字、下划线,长度 1~64:`fg_t_` / `fg_g_` + 会话 ID 去掉非字母数字字符。
- 起止时间策略精度为分钟,目标询问的 `startDate` 精确启动(26.0.0 才有)暂不使用,改用上面的 `HH:mm` 窗口;另配系统提醒作提示仍待实现。
- 策略数量上限 50(超限返回 `1019000004`),历史策略随每次 `sync()` 清理。

## 已知限制与应对

| 限制 | 说明与应对 |
|--|--|
| ACL 仅企业开发者 | 个人账号只能交付 `soft` |
| 设备 / 地区 / 空间 | 仅中国境内 Phone / Tablet 主空间,不支持分身与隐私空间;运行时探测不可用或授权撤回时自动降级到 `SoftEnforcer` 并提示 |
| 拦截 UI | 系统托管,不可自定义 |
| 策略数量上限 50 | `sync()` 主动删除已结束会话的策略,避免累计触发 `1019000004` |
| SDK 版本 | `guard` 需要 6.0.2(22),见上文“SDK 版本门槛”;更低版本的系统只能用 `soft` |

## 尚未验证的假设

下面这些写进了代码,但没有在真机或 DevEco 里验证过,第二阶段先用最小 Demo 逐条确认:

1. **共享时长策略的 token 语义(最高风险)**:官方文档一方面说 `INCLUSIVE_DURATION_TYPE` 必须配 `TRUSTLIST_TYPE`,另一方面说 `TRUSTLIST_TYPE` 表示“管控 `AppInfo` 之外的应用”,又说共享时长是“策略关联的应用共享额度”。本实现按“`AppInfo` 里放规则的 token = 共享额度的应用”编写。如果真机上的实际语义是“管控 `AppInfo` 之外的所有应用”,会把手机上其他应用都限制住,**必须先在真机上确认再启用 `guard`**。
2. 起止时间策略以“起点到次日前一分钟”的窗口、`repeat: []` 表示只执行一次,在 `nextCheckInAt` 之前不限制、之后限制,且回答后撤换策略能立即解除。
3. 系统拦截页拉起本应用时 `want.parameters` 里确实有 `token` 与 `strategyNames`(`AppController` 收到后会把原始参数打到日志,方便对照)。
4. `soft` / `guard` 两个 target 的源集覆盖、`hvigor-config.json5` 的 `modelVersion`(目前写 `5.0.0`,DevEco 版本不同可能提示迁移)、`hypium` 版本号。
5. ArkTS 严格模式下全部 `.ets` 能编译:本机只用 `tsc --strict` + 手写 Kit 声明做过类型检查(`scripts/host-check/verify.sh`),`pages/Index.ets` 的 ArkUI 声明式语法连类型检查都没做。

## 本机自检

没有 DevEco 时,在仓库根目录执行(需要先在 `extension/` 下 `npm ci`):

```
bash harmony/scripts/host-check/verify.sh
```

依次做:向量副本同步检查 → `core` 的 `tsc --strict` + 全部 Hypium 单测(用兼容 shim 跑)→ `entry` 的 soft / guard 变体 `tsc --strict`。它只能抓逻辑与类型自洽问题,不能代替 DevEco 编译、`hvigor test` 和真机验证。在 DevEco 里则对 `core` 模块直接运行 `src/test` 下的 Hypium 用例。

## 可选增强(上架后)

- **实况窗(Live View Kit)**:可用 `TIMER` 场景在状态栏胶囊与锁屏展示倒计时,但正式权限需在 AppGallery Connect 申请且要求应用已上架、月活 ≥ 1000(限工具类、端侧创建、单次 ≤ 8 小时、中国境内手机/平板),仅作为上架后的可选体验增强,不作为第一阶段 `soft` / `guard` 的替代角标。

## 里程碑

1. ✅ `core` HAR + 全部测试向量通过(宿主机用兼容 shim 跑过,DevEco 里的 Hypium 尚未跑过)
2. 🚧 工程骨架、`EntryAbility`、`AppController`、状态持久化、`soft` / `guard` 两个 target、`GuardKitEnforcer` 与真实绑定已写好;ArkUI 目前只有联调用的最小页面(新建规则、授权、选应用、开始时间会话),规则编辑 / Gate / 拦截 / 统计 / 设置(中英文)尚未实现
3. 企业 ACL → `guard` 产物 + 最小验证 Demo(先确认上文“尚未验证的假设”)
4. 真机验证策略链路 → 视情况上架
