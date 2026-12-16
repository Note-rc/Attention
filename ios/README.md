# iOS(FocusGate)

详细方案见 [`docs/platform/ios.md`](../docs/platform/ios.md),跨端总览见 [`docs/platform/README.md`](../docs/platform/README.md)。

行为以 [`docs/spec`](../docs/spec/README.md) 为准;核心逻辑用同一份 `test-vectors` 做一致性测试。

## 现状

目前只有 `FocusCore` 这个 Swift Package;SwiftUI 主 App 与三个扩展**尚未创建**(需要完整 Xcode 与 Family Controls 权益)。

```
ios/
  FocusCore/
    Package.swift
    Sources/FocusCore/               # 状态机 / 合并 / 校验(含托管平台的 usageDue)
    Sources/FocusCoreVectors/        # 不依赖测试框架的向量执行器(VectorSuite)
    Sources/FocusCoreVectorRunner/   # 命令行入口:swift run FocusCoreVectorRunner
    Tests/FocusCoreTests/            # Swift Testing 薄封装,swift test(需要 Xcode)
```

## 计划目录(尚未落地)

```
ios/
  project.yml              # XcodeGen
  FocusGate/               # SwiftUI 主 App
  ShieldConfiguration/     # Screen Time Shield 文案扩展
  ShieldAction/            # Shield 按钮动作扩展
  DeviceActivityMonitor/   # 用量阈值扩展
```

## 测试

```
cd ios/FocusCore
swift run FocusCoreVectorRunner   # 只装了 Command Line Tools 也能跑,逐文件打印 PASS / FAIL
swift test                        # 需要 Xcode 或完整工具链(Testing / XCTest)
```

两者跑的是同一份 `VectorSuite`,覆盖 `fsm.json`、`fsm-managed.json`、`merge.json`,另外还校验导出过滤、导入校验,以及导入时丢弃旧版本的限定时长会话。

## 系统能力

Screen Time API:`FamilyControls`、`ManagedSettings`、`DeviceActivity`。

- 模拟器不可用,需真机
- 开发与上架需 Family Controls 权益(付费 Apple 开发者账号)

## 阶段

1. **FocusCore + 界面**:无需权益,向量全部通过(已完成 FocusCore);SwiftUI 配置与 Gate 页待做
2. **扩展 + 真机拦截**:完整 Xcode、开发权益、Shield / 阈值 / 通知链路
3. **分发**:分发权益 → TestFlight / App Store

## 与 Android 的差异(摘要)

无障碍前台检测与自绘浮层不可用;空闲时由系统 Shield 拦截,Gate 经 Shield 按钮(或通知)进入本 App;用量靠 `DeviceActivity` 阈值触发 `usageDue`(规格见 [`docs/spec/session-fsm.md`](../docs/spec/session-fsm.md))。
