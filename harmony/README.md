# 鸿蒙(FocusGate)

详细方案见 [`docs/platform/harmony.md`](../docs/platform/harmony.md),跨端总览见 [`docs/platform/README.md`](../docs/platform/README.md)。

行为以 [`docs/spec`](../docs/spec/README.md) 为准;核心逻辑用同一份 `test-vectors` 做一致性测试。

## 目录

```
harmony/
  build-profile.json5      # products: soft / guard
  AppScope/                # app.json5、应用图标与名称
  core/                    # HAR @focusgate/core:状态机 / 合并 / 校验 / 守护策略规划 / Enforcer + Hypium 本地单测
  entry/                   # UIAbility + ArkUI
    src/main/              #   soft 与 guard 共用
    src/guard/             #   仅 guard:受限权限 + 真实 Guard Kit 绑定
  scripts/
    sync-vectors.py        # 同步测试向量副本
    host-check/verify.sh   # 没有 DevEco 时的宿主机自检
```

## 系统能力

Screen Time Guard Kit(屏幕时间守护服务)。**不使用**无障碍扩展做前台检测或盖层。

- 设备:Phone / Tablet;地区:中国境内主空间
- SDK:基础能力 6.0.0(20),共享时长策略 6.0.2(22),所以 `guard` 产物的 `compatibleSdkVersion` 是 `6.0.2(22)`;`soft` 产物保持 `5.0.0(12)`
- 真正拦截需 ACL:`ohos.permission.MANAGE_SCREEN_TIME_GUARD`(申请入口目前仅对企业开发者开放)

## 产物

| 产物 | entry target | 说明 |
|--|--|--|
| `soft` | `default` | 无 ACL:界面 + 状态机,不真正拦截 |
| `guard` | `guard` | 有 ACL:`src/guard` 里的权限声明与真实 Guard Kit 绑定覆盖 `src/main` 的占位 |

## 开发流程

- 改了 `docs/spec/test-vectors/*.json` 后,执行 `python3 harmony/scripts/sync-vectors.py` 重新生成 `core/src/test/vectors/VectorData.ets`(不要手改);加 `--check` 只校验是否同步
- 没有 DevEco 时:`bash harmony/scripts/host-check/verify.sh`(需先在 `extension/` 下 `npm ci`)。它跑向量同步检查、`core` 的 `tsc --strict` 与全部 Hypium 单测(兼容 shim)、`entry` 两个变体的类型检查
- 有 DevEco 时:对 `core` 模块运行 `src/test` 下的 Hypium 用例;`soft` / `guard` 用不同 product 构建

## 现状

- 已完成:`core` 纯逻辑与单测、工程骨架、`AppController` / `StateStore`、`GuardKitEnforcer` 与真实绑定、`EntryAbility`(`onCreate` / `onNewWant` 解析系统拦截页的 want)
- 联调用最小界面:新建规则、授权、选应用、开始时间会话。规则编辑、Gate / 询问、统计、设置等完整界面**尚未实现**
- **没有在 DevEco 里编译过,也没有真机验证过**。未验证的假设清单见 [`docs/platform/harmony.md`](../docs/platform/harmony.md) 的“尚未验证的假设”,其中共享时长策略的 token 语义风险最高,启用 `guard` 前必须先在真机确认

## 与 Android 的差异(摘要)

无障碍路线不可用;系统拦截页样式不可自定义;Gate / 询问在本 App 内完成;用量与打断依赖守护策略,入口 want 携带 `token` / `strategyNames`,由 `resolveGuardWant` 推断 `usageDue` 与 `open`(先 `usageDue` 后 `open`)。
