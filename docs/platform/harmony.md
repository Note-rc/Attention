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
  build-profile.json5
  core/                       # HAR:ArkTS 纯逻辑 + Hypium 测试
  entry/                      # UIAbility + ArkUI
  README.md
```

产物拆分(hvigor `products`):

| 产物 | 拦截 | 权限 | 适用账号 |
|--|--|--|--|
| `soft` | 否,仅通知与界面 | 无 Guard ACL | 个人 / 企业 |
| `guard` | 是 | `ohos.permission.MANAGE_SCREEN_TIME_GUARD` | 企业(ACL 已批) |

`soft` 的 `module.json5` **不**声明上述权限,避免无 ACL 时签名失败。

## core HAR

从 [extension/src/core](../../extension/src/core)(TypeScript)移植到 ArkTS:类型、FSM、合并、校验、统计与轻量引擎。

注意 ArkTS 约束更严(如避免 `any`,对象字面量需显式类型)。

- Hypium 本地单测读取 `docs/spec/test-vectors/*.json`
- **不需要**华为账号即可跑核心测试
- 接口注释:`参数: 含义`

## Enforcer

```ts
/**
 * sync: 按当前规则与运行态同步系统拦截 / 策略
 * clear: 清除本应用写下的全部限制与策略
 */
interface Enforcer {
  sync(state: AppState): Promise<void>
  clear(): Promise<void>
}
```

- `GuardKitEnforcer`:调用 Screen Time Guard Kit;每次 `sync()` 除写入当前策略外,需显式清理已结束或失效会话对应的历史策略,防止触达 50 条上限(错误码 `1019000004`);启动时做运行时能力探测(地区、隐私空间、应用分身、授权是否有效),不可用时自动降级到 `SoftEnforcer` 并在界面提示
- `SoftEnforcer`:空操作或仅本地提醒,供界面与状态机联调及能力受限设备降级使用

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

  Note over Kit: 空闲或锁定时已 setAppsRestriction
  User->>System: 打开受控 App
  System->>App: 跳转 want(token, strategyNames, ...)
  App->>FSM: open; 若策略已触发则 usageDue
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

处理:

1. 按 token 找到规则 → 送入 `open`
2. 若 `strategyNames` 含本应用写入的策略名 → 视为系统已触发 → 送入 `usageDue`。由于系统不主动后台唤醒本应用,时间控制会话延迟结算时,FSM 以 `min(wantAt, deadlineAt)` 作为 `endedAt` 上界并据此计算 `lockedUntil`,避免用户几小时后切回时被延迟误锁(写进 `fsm-managed.json`)

Gate / 询问只能在本应用页面完成(系统拦截页文案与样式不可自定义)。

### 会话进行中

Gate 选定后:

1. 摘掉该规则的访问限制,并在 `GuardKitEnforcer.sync()` 中清理已结束会话的历史策略
2. 按模式建立守护策略(策略名仅字母、数字、下划线 → 会话 ID 去掉连字符):

| 场景 | 策略 |
|--|--|
| 时间控制 | 共享时长策略(`INCLUSIVE_DURATION_TYPE`),额度 = `durationMin`,用尽后系统限制 |
| 锁定 | 总时长策略(`TOTAL_DURATION_TYPE`),时长 = `lockoutMin`,启动后立即持续限制 |
| 目标询问 | 起止时间策略 + `startGuardStrategy(name, startDate)` 在 `nextCheckInAt` 启动强制打断;另配系统提醒作提示 |

精度为分钟;策略数量上限 50(超限返回 `1019000004`,必须随 `sync()` 清理历史策略)。

## 已知限制与应对

| 限制 | 说明与应对 |
|--|--|
| ACL 仅企业开发者 | 个人账号只能交付 `soft` |
| 设备 / 地区 / 空间 | 仅中国境内 Phone / Tablet 主空间,不支持分身与隐私空间;运行时探测不可用或授权撤回时自动降级到 `SoftEnforcer` 并提示 |
| 拦截 UI | 系统托管,不可自定义 |
| 策略数量上限 50 | `sync()` 主动停止并删除已结束会话的策略,避免累计触发 `1019000004` |
| 策略语义细节 | 共享时长用尽行为、`TOTAL_DURATION_TYPE` 与 `startDate` 精度等文档未逐条写透,**须真机验证**;第二阶段先做最小验证 Demo |

## 可选增强(上架后)

- **实况窗(Live View Kit)**:可用 `TIMER` 场景在状态栏胶囊与锁屏展示倒计时,但正式权限需在 AppGallery Connect 申请且要求应用已上架、月活 ≥ 1000(限工具类、端侧创建、单次 ≤ 8 小时、中国境内手机/平板),仅作为上架后的可选体验增强,不作为第一阶段 `soft` / `guard` 的替代角标。

## 里程碑

1. `core` HAR + 全部测试向量通过
2. ArkUI:规则 / 编辑 / Gate / 拦截 / 统计 / 设置(中英文)+ `SoftEnforcer`
3. 企业 ACL → `guard` 产物 + 最小验证 Demo
4. 真机验证策略链路 → 视情况上架
