# 鸿蒙(FocusGate)

详细方案见 [`docs/platform/harmony.md`](../docs/platform/harmony.md),跨端总览见 [`docs/platform/README.md`](../docs/platform/README.md)。

行为以 [`docs/spec`](../docs/spec/README.md) 为准;核心逻辑用同一份 `test-vectors` 做一致性测试。

## 目录

```
harmony/
  build-profile.json5      # products: soft / guard
  AppScope/                # app.json5、应用图标与名称
  core/                    # HAR @focusgate/core:状态机 / 合并 / 校验 / 规则校验 / 统计 / 路由 / 守护策略规划 / inbox / Enforcer / 诊断日志(log/) + Hypium 本地单测
  entry/                   # UIAbility + ArkUI
    src/main/              #   soft 与 guard 共用:EntryAbility / AppController / StateStore / InboxStore / Notifier / log(AppLog) / pages(Navigation + Tabs)
    src/guard/             #   仅 guard:真实 Guard Kit 绑定与守护扩展(后台结算 + 通知)
  scripts/
    sync-vectors.py        # 同步测试向量副本
    host-check/verify.sh   # 没有 DevEco 时的宿主机自检(含诊断日志端到端)
    verify-hap.py          # 检查 HAP 的权限、源集与守护扩展声明
    device-smoke.sh        # 真机冒烟辅助:安装 / 启动 / 截图 / 点按 / hilog / 应用诊断日志(applog)
```

## 系统能力

Screen Time Guard Kit(屏幕时间守护服务)。**不使用**无障碍扩展做前台检测或盖层。

- 设备:Phone / Tablet;地区:中国境内主空间
- SDK:基础能力 6.0.0(20),共享时长策略 6.0.2(22),所以 `guard` 产物的 `compatibleSdkVersion` 是 `6.0.2(22)`;`soft` 产物保持 `5.0.0(12)`
- 真正拦截需 ACL:`ohos.permission.MANAGE_SCREEN_TIME_GUARD`。正式申请指南注明企业入口限制;本地调试另有 DevEco 自动签名配置 ACL 的通道,应先核对实际调试 Profile,不能直接认定个人开发只能运行 `soft`。见[屏幕时间守护调试 FAQ](https://developer.huawei.com/consumer/cn/doc/harmonyOS-faqs/faqs-screentimeguard-1/)与[自动签名说明](https://developer.huawei.com/consumer/cn/doc/HarmonyOS-Guides/ide-signing-auto/)。

## 产物

| 产物 | entry target | 说明 |
|--|--|--|
| `soft` | `default` | 无 ACL:界面 + 状态机,不真正拦截 |
| `guard` | `guard` | 系统守护实现;需 ACL 与签名后才能真机使用 |

## 开发流程

- 改了 `docs/spec/test-vectors/*.json` 后,执行 `python3 harmony/scripts/sync-vectors.py` 重新生成 `core/src/test/vectors/VectorData.ets`(不要手改);加 `--check` 只校验是否同步
- 没有 DevEco 时:`bash harmony/scripts/host-check/verify.sh`(需先在 `extension/` 下 `npm ci`)。它跑向量同步检查、`core` 的 `tsc --strict` 与全部 Hypium 单测(兼容 shim,154 项)、`entry` 两个变体的类型检查、守护绑定的集成测试(Kit mock)和诊断日志的端到端测试(真实 `AppController` / `AppLog` / 守护扩展,分三个进程复现"建会话 → 扩展回调 → 主进程重启结算")
- 有 DevEco 时:对 `core` 模块运行 `src/test` 下的 Hypium 用例;`soft` / `guard` 用不同 product 构建

## 生成 HAP

在仓库根目录设置本机工具路径,然后进入 `harmony/` 构建:

```bash
export DEVECO_HOME=/Applications/DevEco-Studio.app/Contents
export DEVECO_SDK_HOME="$DEVECO_HOME/sdk"
export NODE_HOME="$DEVECO_HOME/tools/node"
export JAVA_HOME="$DEVECO_HOME/jbr/Contents/Home"
export PATH="$JAVA_HOME/bin:$NODE_HOME/bin:$DEVECO_HOME/tools/ohpm/bin:$DEVECO_HOME/tools/hvigor/bin:$PATH"
cd harmony
ohpm install
hvigorw --mode module -p product=soft -p module=entry@default -p buildMode=debug assembleHap --no-daemon --type-check
hvigorw --mode module -p product=guard -p module=entry@guard -p buildMode=debug assembleHap --no-daemon --type-check
python3 scripts/verify-hap.py soft entry/build/soft/outputs/default/entry-default-unsigned.hap
python3 scripts/verify-hap.py guard entry/build/guard/outputs/guard/entry-guard-unsigned.hap
```

已验证 DevEco 自动签名的本地调试通道:生成的 debug Profile 含 `ohos.permission.MANAGE_SCREEN_TIME_GUARD`,并绑定一台调试手机。`guard` 已签名 HAP 已成功安装到 nova 14 Ultra(HarmonyOS 7.0.0)。这不等于取得正式发布资格。

## 真机冒烟

`scripts/device-smoke.sh` 封装了 `hdc` 的常用操作(设备序列号用 `DEVICE` 指定):

```bash
export DEVICE=<hdc list targets 里的序列号>
scripts/device-smoke.sh install entry/build/guard/outputs/guard/entry-guard-signed.hap
scripts/device-smoke.sh launch          # 唤醒、强制停止并重新启动
scripts/device-smoke.sh shot rules      # 截图到 /tmp/rules.png(用 uitest screenCap)
scripts/device-smoke.sh tap 636 1487    # 设备像素坐标(本机 1272x2860)
scripts/device-smoke.sh applog 'session END|want 解析'   # 应用自己的诊断日志(主进程 + 守护扩展按时间合并),参数是过滤正则
scripts/device-smoke.sh applog-clear                      # 清空设备上的诊断日志
```

诊断日志是排查“为什么这时弹了拦截 / 会话为什么结束”的主要依据,格式与读法见 [`docs/platform/harmony.md`](../docs/platform/harmony.md) 的“诊断日志”。

**签名过期**:DevEco 自动签名生成的 debug Profile 只有 14 天有效期,过期后命令行构建在签名一步报 `The certificate has expired`(编译与打包本身不受影响)。需要在 DevEco 里重新执行“自动签名”(手机连着、已登录华为账号)。

逐项清单见 [`docs/platform/harmony.md`](../docs/platform/harmony.md) 的“真机清单”。

本机签名配置保存在 Git 忽略的 `signing-config.local.json`(内容为 DevEco 生成的 `app.signingConfigs` 数组,文件权限 0600),由 `hvigorfile.ts` 加载并用于 `guard`。新环境请先在 DevEco 配置自动签名,随后将该数组移入本地文件,清空共享 `build-profile.json5` 的签名配置及 product 的 `signingConfig` 引用,避免提交证书路径和密码。未配置签名的环境输出 unsigned HAP;本机已签名产物为 `entry/build/guard/outputs/guard/entry-guard-signed.hap`。

`entry` 的 `guard` target 显式配置 `sourceRoots`;工厂通过 `entry/ets/enforcer/GuardBindingFactory` 选择变体。模块配置文件不会自动随源集合并。main 中声明守护权限以供 DevEco 自动签名申请 ACL;根目录 `hvigorfile.ts` 仅在 `guard` product 保留该声明,构建 `soft` / `default` 时明确移除,并核对最终 HAP 权限清单。

## 现状

- 已完成:`core` 纯逻辑与单测、工程骨架、`AppController` / `StateStore` / `InboxStore`、`GuardKitEnforcer` 与真实绑定、`EntryAbility`(`onCreate` / `onNewWant` 解析系统拦截页与通知点击的 want)、守护扩展(`onStart` 写 inbox + 尽力发通知)。
- 界面:`Navigation` + 底部 `Tabs`(规则 / 统计 / 设置),规则编辑、守门(写目标 + 回看间隔)、目标询问;文案有 `base` / `zh_CN` / `en_US` 三套资源。开发者区(设置页底部)有真机实验场(`guard` 才显示)。
- **没有做**:导出 / 导入;自定义系统拦截页。
- **限定时长已移除**:应用只帮你守住注意力(写目标 + 定期回看),没有使用时长上限、冷静期与紧急解锁。旧版本留下的限定时长会话读取时直接丢弃,规则里的旧字段忽略。
- 已使用本机 DevEco 工具链与 HarmonyOS SDK 6.1.1(API 24) 编译 `soft` / `guard` debug HAP 并校验。137 项宿主机核心测试与两个变体的类型检查通过(移除限定时长之后只重跑了宿主机自检,尚未用 DevEco 重新编译)。**`guard` 在移除限定时长之前已在真机逐项验证**:授权、选应用、规则增删改、Gate、后台结算、通知点击回流、目标询问、统计与设置;移除之后的版本待重新回归。**尚未验证**:全屏视频被打断、通知冷启动、英文界面实机、设备侧 Hypium、`soft` 装机。详见 [`docs/platform/harmony.md`](../docs/platform/harmony.md) 的“尚未验证的假设”。

## 与 Android 的差异(摘要)

无障碍路线不可用;系统拦截页样式不可自定义;Gate / 询问在本 App 内完成;用量与打断依赖守护策略,入口 want 携带 `token` / `strategyNames`,由 `resolveGuardWant` 推断 `usageDue` 与 `open`(先 `usageDue` 后 `open`)。
