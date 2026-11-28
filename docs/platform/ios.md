# iOS 端方案

总览见 [README.md](README.md)。工程目录见 [`ios/`](../../ios/README.md)。

## 能力边界

| 适配层能力 | 实现方式 |
|--|--|
| 打开检测 | 不主动检测;空闲 / 锁定时对目标加 Shield,用户打开受控 App 即见系统拦截层 |
| 守门界面 | Shield 文案 + 主按钮进入本 App 的 Gate 页 |
| 定时 / 用量 | `DeviceActivity` 用量阈值 → `usageDue`;`deadlineAt` + `tick` 作墙钟兜底 |
| 强制拦截 | `ManagedSettingsStore.shield` |
| 本地存储 | App Group 容器内 JSON |

模拟器不支持 Family Controls,必须真机。

## 目录规划

```
ios/
  project.yml                 # XcodeGen,工程可复现
  FocusCore/                  # Swift Package:纯逻辑 + 测试
  FocusGate/                  # SwiftUI 主 App
  ShieldConfiguration/        # 扩展:Shield 文案与按钮
  ShieldAction/               # 扩展:Shield 按钮动作
  DeviceActivityMonitor/      # 扩展:用量阈值回调
  README.md
```

## FocusCore

把 Android / Chrome 侧的 Types、Constants、Fsm、Merge、Targets、Validate、Stats 移植为纯 Swift,再加与 Android 同形的轻量 Engine。

- 测试读取仓库根下 `docs/spec/test-vectors/*.json`(含日后的 `fsm-managed.json`)
- **不需要 Apple 账号**,命令行 `swift test` 即可
- 接口注释:`参数: 含义`

## 存储

放在 App Group,原子写入(先写临时文件再替换),多进程用文件协调:

| 文件 | 谁读写 | 内容 |
|--|--|--|
| `state.json` | App + 扩展 | 规则、运行态、设置(尽量小) |
| `history.json` | 仅 App | 已结束会话 |
| 待合并会话文件 | 扩展追加 / App 合并 | 扩展内存上限约 6 MB,禁止在扩展里拉整份历史 |

## 目标模型

- 每条规则对应一个 `FamilyActivitySelection`,序列化后写入 `GuardTarget{ kind: 'ios', value }`
- 拿不到包名 / 应用名,`label` 为空;统计按**规则名**展示
- 规则编辑页用系统 `FamilyActivityPicker` + SwiftUI token `Label` 显示图标与名称

## 事件到系统能力

```mermaid
sequenceDiagram
  participant User
  participant Shield
  participant App
  participant Monitor as DeviceActivityMonitor
  participant FSM as FocusCore

  Note over Shield: 空闲或锁定时已加 shield
  User->>Shield: 打开受控 App
  Shield->>App: 主按钮进入 Gate
  App->>FSM: open / startTime 或 startGoal
  App->>Shield: 摘掉该规则 shield
  App->>Monitor: startMonitoring 用量阈值
  Monitor->>FSM: usageDue
  Monitor->>Shield: 重新加 shield(锁定或询问样式)
```

### 空闲 / 锁定

- 每条规则一个命名 `ManagedSettingsStore`
- `shield.applications`(及如需的类别 / 域名)设为所选集合
- 用户打开受控应用 → 系统展示 Shield

### Shield 三种样式(`ShieldConfiguration`)

由扩展读 `state.json` 中的运行态渲染:

1. **守门**:需选时长或填目标
2. **已锁定**:显示解锁时间(惰性判断 `lockedUntil`,不必单独计时器)
3. **询问中**:目标会话用量到点

### 进入 Gate(`ShieldAction`)

- iOS 26.5+:主按钮返回 `.openParentalControlsApp`
- 更早版本:App Group 写入意图 + 发本地通知,用户点通知进 App;无通知权限时 Shield 只保留「关闭」
- 回桌面对应 `.close`

### 会话进行中

Gate 选定后:

1. 对该规则 store **摘掉** shield
2. `DeviceActivityCenter.startMonitoring`,用量阈值:
   - 时间控制 = `durationMin`
   - 目标会话 = 当前询问间隔
3. `eventDidReachThreshold` → 送入 `usageDue` → 重新加 shield(锁定或询问样式);目标询问可再发时间敏感通知

### 询问按钮

- Shield:「还没完成」→ `notYet`;「完成了」→ `done`
- `giveUp` 仅在 App 内提供

## 已知限制与应对

| 限制 | 应对 |
|--|--|
| Family Controls 开发 / 分发权益 | 付费账号申请;上架时主 App 与每个扩展各申请一次 |
| token 偶发漂移 | 未知 token → 通用守门样式 |
| 阈值过早触发 | 记录监控开始时刻;墙钟不足阈值 90% 则重新监控 |
| 监控活动 ≤20、shield token ≤50、命名 store ≤50 | 规则数与每规则活动数在校验中限制 |
| 日程最短约 15 分钟 | 5 / 10 分钟档位靠用量阈值;日程仅兜底 |

## 里程碑

1. `FocusCore` + 全部测试向量通过
2. SwiftUI:规则列表 / 编辑 / Gate / Blocked / 统计 / 设置(中英文)
3. 三个扩展 + Enforcer,真机验证 Shield → 阈值 → 通知全链路
4. 分发权益 → TestFlight
