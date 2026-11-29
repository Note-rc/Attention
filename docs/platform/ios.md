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

最低支持版本:**iOS 16+**(支持个人模式 `FamilyControls` `.individual` 授权);Shield 主按钮直接拉起主 App(`.openParentalControlsApp`)需 **iOS 26.5+**,更低版本走本地通知兜底。模拟器不支持 Family Controls,必须真机。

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

- 测试读取仓库根下 `docs/spec/test-vectors/*.json`(`fsm.json`、`fsm-managed.json`、`merge.json`)
- **不需要 Apple 账号**
- 向量执行器放在不依赖任何测试框架的 `FocusCoreVectors` target(`VectorSuite`),分别被两处调用:
  - `swift run FocusCoreVectorRunner`:只需要 Command Line Tools(没有 Xcode)就能跑,逐文件打印 PASS / FAIL,有失败时退出码为 1
  - `swift test`:`FocusCoreTests` 里用 Swift Testing 做的薄封装,需要 Xcode 或完整工具链自带的 Testing / XCTest;只装 Command Line Tools 时无法编译测试 target
- 合并时 `ios` 目标属于设备本地数据:远端规则胜出整条替换时,保留本机的 `ios` 目标,丢弃远端携带的(见 [merge.md](../spec/merge.md))
- 接口注释:`参数: 含义`

## 存储

放在 App Group,采用**原子写 JSON + 单写者合并**(先写临时文件再替换),避免在扩展进程里使用 WAL SQLite 或长时间持锁导致挂起触发 `0xdead10cc`:

| 文件 | 谁读写 | 内容 |
|--|--|--|
| `state.json` | App 写 / 扩展只读 | 规则、运行态、设置(尽量小) |
| `history.json` | 仅 App | 已结束会话 |
| 扩展 inbox / 待合并文件 | 各扩展写独立文件 / App 合并 | 扩展动作与已结束会话;扩展内存上限约 6 MB,禁止拉整份历史 |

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

1. 对该规则 store **摘掉** shield(若存在跨规则分类重叠,见下方限制处理)
2. `DeviceActivityCenter.startMonitoring`:
   - 每次会话使用独立 `DeviceActivityName`(如 `session_<sessionId>`),会话结束或替换时显式 `stopMonitoring` 释放名额
   - `DeviceActivityEvent` 必须设置 `includesPastActivity: false`,用量阈值:时间控制 = `durationMin`,目标会话 = 当前询问间隔
   - **后台墙钟兜底**:主 App 挂起后无法跑 `tick`;对 `>= 15` 分钟的会话,将 `DeviceActivitySchedule.intervalEnd` 设为 `deadlineAt`,用扩展里的 `intervalDidEnd` 兜底重新加 shield(系统回调允许轻微延迟);`< 15` 分钟的会话靠用量阈值 + 本地通知提醒
3. `eventDidReachThreshold` / `intervalDidEnd` 按 `sessionId` 做幂等校验(忽略过期会话的晚到回调)→ 送入 `usageDue` → 重新加 shield(锁定或询问样式);目标询问可再发时间敏感通知

### 询问按钮

- Shield:「还没完成」→ `notYet`;「完成了」→ `done`
- `giveUp` 仅在 App 内提供

## 已知限制与应对

| 限制 | 应对 |
|--|--|
| Family Controls 开发 / 分发权益 | 付费账号申请;上架时主 App 与每个扩展各申请一次 |
| token 偶发漂移 | 未知 token → 通用守门样式 |
| 阈值过早触发 | 记录监控开始时刻;墙钟不足阈值 90% 则重新监控;事件设置 `includesPastActivity: false` |
| 跨规则分类 / 应用重叠 | 多个命名 store 呈「最严格者胜」;在 `Enforcer.sync` 中合并有效 shield 集合(单 store 内用 `.specific(categories, except: apps)` 表达放行例外),或在校验时禁止重叠 |
| 监控活动 ≤20、shield token ≤50、命名 store ≤50 | 规则数与每规则活动数在校验中限制,会话结束及时 `stopMonitoring` |
| 日程最短约 15 分钟 | 5 / 10 分钟档位靠用量阈值 + 本地通知;≥15 分钟用 `intervalEnd = deadlineAt` 兜底 |

## 可选增强(MVP 之后)

- **桌面 Widget / App Intents / 快捷指令自动化**:作为低摩擦快捷入口(如「打开某 App 时直接跳转 Gate 页」),补充但不替代 Shield 主路径。
- **Live Activities(灵动岛 / 锁屏实时活动)**:展示会话倒计时,需独立 Widget Extension 且只能在前台启动,作为可选体验增强。

## 里程碑

1. `FocusCore` + 全部测试向量通过
2. SwiftUI:规则列表 / 编辑 / Gate / Blocked / 统计 / 设置(中英文)
3. 三个扩展 + Enforcer,真机验证 Shield → 阈值 → 通知全链路
4. 分发权益 → TestFlight
