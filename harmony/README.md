# 鸿蒙(FocusGate)

本目录为鸿蒙原生端工程占位。详细方案见 [`docs/platform/harmony.md`](../docs/platform/harmony.md),跨端总览见 [`docs/platform/README.md`](../docs/platform/README.md)。

行为以 [`docs/spec`](../docs/spec/README.md) 为准;核心逻辑用同一份 `test-vectors` 做一致性测试。

## 计划目录

```
harmony/
  build-profile.json5
  core/          # HAR:ArkTS 纯逻辑 + Hypium 测试
  entry/         # UIAbility + ArkUI
```

## 系统能力

Screen Time Guard Kit(屏幕时间守护服务)。**不使用**无障碍扩展做前台检测或盖层。

- 设备:Phone / Tablet;地区:中国境内主空间
- 真正拦截需 ACL:`ohos.permission.MANAGE_SCREEN_TIME_GUARD`(申请入口目前仅对企业开发者开放)

## 产物

| 产物 | 说明 |
|--|--|
| `soft` | 无 ACL:界面 + 状态机 + 通知,不真正拦截 |
| `guard` | 有 ACL:完整 Guard Kit 拦截与策略 |

## 阶段

1. **core + 界面 + soft**:无需企业资质,Hypium 跑通向量
2. **guard + 真机**:企业 ACL、最小验证 Demo、策略链路
3. **上架**:视账号与政策

## 与 Android 的差异(摘要)

无障碍路线不可用;系统拦截页样式不可自定义;Gate / 询问在本 App 内完成;用量与打断依赖守护策略,入口 want 携带 `token` / `strategyNames` 以推断 `open` 与 `usageDue`(规格待补充)。
