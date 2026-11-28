# iOS(FocusGate)

本目录为 iOS 原生端工程占位。详细方案见 [`docs/platform/ios.md`](../docs/platform/ios.md),跨端总览见 [`docs/platform/README.md`](../docs/platform/README.md)。

行为以 [`docs/spec`](../docs/spec/README.md) 为准;核心逻辑用同一份 `test-vectors` 做一致性测试。

## 计划目录

```
ios/
  project.yml              # XcodeGen
  FocusCore/               # Swift Package:FSM / 合并 / 引擎 + 测试
  FocusGate/               # SwiftUI 主 App
  ShieldConfiguration/     # Screen Time Shield 文案扩展
  ShieldAction/            # Shield 按钮动作扩展
  DeviceActivityMonitor/   # 用量阈值扩展
```

## 系统能力

Screen Time API:`FamilyControls`、`ManagedSettings`、`DeviceActivity`。

- 模拟器不可用,需真机
- 开发与上架需 Family Controls 权益(付费 Apple 开发者账号)

## 阶段

1. **FocusCore + 界面**:无需权益,`swift test` 跑通向量,SwiftUI 配置与 Gate 页
2. **扩展 + 真机拦截**:完整 Xcode、开发权益、Shield / 阈值 / 通知链路
3. **分发**:分发权益 → TestFlight / App Store

## 与 Android 的差异(摘要)

无障碍前台检测与自绘浮层不可用;空闲时由系统 Shield 拦截,Gate 经 Shield 按钮(或通知)进入本 App;用量靠 `DeviceActivity` 阈值触发 `usageDue`(规格待补充)。
