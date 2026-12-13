# iOS 与鸿蒙端实现方案

本目录描述在 iOS 与鸿蒙上实现「注意力(Attention)」的方案。行为仍以 [`docs/spec`](../spec/README.md) 为唯一依据;两端用原生语言各自实现,用同一份 `test-vectors` 保证核心逻辑一致。

- [iOS 方案](ios.md)
- [鸿蒙方案](harmony.md)

对应工程目录(实现时落地):

- [`ios/`](../../ios/README.md)
- [`harmony/`](../../harmony/README.md)

## 结论摘要

| | 能否做 | 系统能力 | 与 Android/Chrome 的主要差异 |
|--|--|--|--|
| **iOS** | 可以 | Screen Time API(`FamilyControls` / `ManagedSettings` / `DeviceActivity`) | 无前台检测、无自绘浮层;Gate 经 Shield / 通知进入本 App |
| **鸿蒙** | 可以(受限) | Screen Time Guard Kit | 同上;拦截页由系统绘制;ACL 目前仅企业开发者可申请 |

两端**不能**照搬 Android 的无障碍服务 + 盖层 Activity,也不能照搬 Chrome 的网络重定向。必须走系统托管拦截:系统负责挡住受控应用,本应用只维护意图(是否放行)和状态机运行态。

## 总体架构

```mermaid
flowchart LR
  subgraph spec [docs/spec]
    fsm[session-fsm 与 test-vectors]
  end
  fsm --> iosCore[FocusCore Swift Package]
  fsm --> hmCore[core HAR ArkTS]
  iosCore --> iosApp[iOS App 与 3 个扩展]
  hmCore --> hmApp[鸿蒙 entry 模块]
  iosApp --> screenTime[Screen Time API]
  hmApp --> guardKit[Screen Time Guard Kit]
```

规格已预留目标类型 `kind: 'ios' | 'harmony'`(见 [data-model.md](../spec/data-model.md)):

- iOS:`value` 为序列化的 `FamilyActivitySelection`
- 鸿蒙:`value` 为系统不透明 token

二者均为**仅本设备**数据,不可跨设备同步或复用。

## 托管平台约定(已写入规格)

下面这些已经落到 [session-fsm.md](../spec/session-fsm.md)(「托管平台约定」)、[merge.md](../spec/merge.md) 与 `fsm-managed.json`,四端实现(Chrome / Android / iOS FocusCore / 鸿蒙 core)已对齐;现有 Android / Chrome 行为不变:

1. **不发 `leave` / `return`**:检测不到前台与离开,`graceLeaveSec` 在这两端不生效,设置里隐藏。
2. **新增事件 `usageDue { at }`**:系统确认已用满当前计时段。
   - 时间控制会话:等同到期 → `expired` + 按 `lockoutMin` 锁定 + `block{expired}`。当系统只能延迟感知(如鸿蒙经拦截页 `want` 推断)时,`endedAt` 取 `min(at, deadlineAt)` 作为上界,并据此计算 `lockedUntil = endedAt + lockoutMin * 60000`,与 Chrome / Android 对齐,避免用户几小时后返回时被延迟误锁。
   - 目标会话且未在询问中:进入询问 → `promptCheckIn`。
3. **`deadlineAt` 作墙钟兜底**:系统回调丢失时由 `tick` 或平台日程到期回调补上;与系统用量取较早者生效。离开期间墙钟不暂停,比 Android 更严——写进规格。
4. **导出 / 导入与校验**:导出过滤仅本设备的 `ios` / `harmony` 目标;导入校验字段类型、`mode` / `strictness` 枚举及数值范围,但不因跨设备合并触发 `target_conflict`。**设备本地目标在合并时只保留本机的**:远端规则胜出整条替换时,本机已选好的 `ios` / `harmony` token 会保留,远端携带的丢弃(`merge.json` 里“设备本地目标”开头的用例)。
5. **测试向量** `fsm-managed.json` 覆盖 `usageDue`(含 `at > deadlineAt` 延迟结算场景);已有向量不动。

## 分阶段交付

### 第一阶段(不依赖开发者权益)

可并行:

- 规格补充与 `fsm-managed.json`
- iOS:`FocusCore` 通过全部向量(`swift run FocusCoreVectorRunner`,完整工具链下也可 `swift test`);SwiftUI 配置界面待做
- 鸿蒙:`core` HAR + Hypium 通过全部向量(宿主机用兼容 shim 跑过);`soft` / `guard` 两个产物、`GuardKitEnforcer`、守护扩展(后台结算 + 通知)、按使用量计时和完整界面(规则 / 统计 / 设置 + 规则编辑 / 守门 / 冷静期 / 询问,中英文)均已用 DevEco 编译,`guard` 已在真机逐项验证;导出 / 导入未做,全屏视频打断与英文界面实机待验证

### 第二阶段(账号与权益到位后)

- iOS:完整 Xcode、Family Controls 开发权益、三个扩展、真机验证
- 鸿蒙:企业开发者 ACL、`guard` 产物(需要 SDK 6.0.2(22) 及以上);策略链路已在调试签名的真机上验证,正式发布前再补 [harmony.md](harmony.md) 里“尚未验证的假设”

### 分发

- iOS:申请 Family Controls 分发权益后走 TestFlight / App Store(主 App 与每个扩展各申请一次)
- 鸿蒙:视企业账号与上架政策决定

## 本机与账号前置条件

| 项 | 现状 / 要求 |
|--|--|
| Swift CLI | 只装 Command Line Tools 时可跑 `swift run FocusCoreVectorRunner`;`swift test` 需要 Xcode 或完整工具链 |
| 完整 Xcode | 编 App / 扩展、真机调试需要 |
| Apple 付费开发者 | Family Controls 开发与分发权益需要 |
| DevEco Studio | 本机已装,可用于鸿蒙工程 |
| 华为企业开发者 | `ohos.permission.MANAGE_SCREEN_TIME_GUARD` 申请入口目前仅对企业开放;个人账号只能跑 `soft` 产物 |

无企业资质时:鸿蒙第二阶段暂停,只交付 `soft` 产物与规格。

## 与现有端的关系

- 核心状态机、合并、常量继续以 [`docs/spec`](../spec/README.md) 为准,与 [extension/src/core](../../extension/src/core)、[android/.../core](../../android/app/src/main/java/app/focusgate/core) 对齐移植。
- Android 引擎通过 [`Platform`](../../android/app/src/main/java/app/focusgate/engine/Platform.kt) 适配系统;iOS / 鸿蒙同样只经「引擎 → Enforcer / 扩展」接触系统 API。
- 新增接口与类型注释统一为规格约定的 `参数: 含义` 格式。
