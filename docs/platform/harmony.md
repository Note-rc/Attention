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

- `GuardKitEnforcer`:调用 Screen Time Guard Kit
- `SoftEnforcer`:空操作或仅本地提醒,供界面与状态机联调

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
2. 若 `strategyNames` 含本应用写入的策略名 → 视为系统已触发 → 送入 `usageDue`(时间以收到 want 为准,与真实触发时刻可能略有偏差,写进规格)

Gate / 询问只能在本应用页面完成(系统拦截页文案与样式不可自定义)。

### 会话进行中

Gate 选定后:

1. 摘掉该规则的访问限制
2. 按模式建立守护策略(策略名仅字母、数字、下划线 → 会话 ID 去掉连字符):

| 场景 | 策略 |
|--|--|
| 时间控制 | 共享时长策略,额度 = `durationMin`,用尽后系统限制 |
| 锁定 | 总时长策略,时长 = `lockoutMin` |
| 目标询问 | 起止时间策略 + `startGuardStrategy(name, startDate)` 在 `nextCheckInAt` 启动强制打断;另配系统提醒作提示 |

精度为分钟;策略数量上限 50。

## 已知限制

| 限制 | 说明 |
|--|--|
| ACL 仅企业开发者 | 个人账号只能交付 `soft` |
| 设备 / 地区 | Phone、Tablet;中国境内主空间;不分身 / 隐私空间 |
| 拦截 UI | 系统托管,不可自定义 |
| 策略语义细节 | 共享时长用尽行为、`startDate` 精度等文档未逐条写透,**须真机验证**;第二阶段先做最小验证 Demo |

## 里程碑

1. `core` HAR + 全部测试向量通过
2. ArkUI:规则 / 编辑 / Gate / 拦截 / 统计 / 设置(中英文)+ `SoftEnforcer`
3. 企业 ACL → `guard` 产物 + 最小验证 Demo
4. 真机验证策略链路 → 视情况上架
