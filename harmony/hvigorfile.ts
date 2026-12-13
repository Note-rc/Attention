import { hvigor, HvigorNode } from '@ohos/hvigor'
import { appTasks, OhosAppContext, OhosHapContext, OhosPluginId } from '@ohos/hvigor-ohos-plugin'
import { existsSync, readFileSync } from 'fs'
import { join } from 'path'

// 调试证书路径与密码只存本机,避免进入版本控制。
hvigor.getRootNode().afterNodeEvaluate((node: HvigorNode) => {
  const app = node.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext
  const localSigning = join(app.getProjectPath(), 'signing-config.local.json')
  if (!existsSync(localSigning)) return
  const profile = app.getBuildProfileOpt()
  profile.app.signingConfigs = JSON.parse(readFileSync(localSigning, 'utf8'))
  const guard = profile.app.products.find((product) => product.name === 'guard')
  if (guard !== undefined) guard.signingConfig = 'default'
  app.setBuildProfileOpt(profile)
})

// module.json5 不会随 sourceRoots 叠加。main 的声明供 DevEco 自动签名申请 ACL;
// 构建时仅 guard product 保留受限权限,基础测试版明确移除。
hvigor.nodesEvaluated(() => {
  const root = hvigor.getRootNode()
  const app = root.getContext(OhosPluginId.OHOS_APP_PLUGIN) as OhosAppContext
  const guarded = app.getCurrentProduct().getProductName() === 'guard'
  root.subNodes((node: HvigorNode) => {
    const hap = node.getContext(OhosPluginId.OHOS_HAP_PLUGIN) as OhosHapContext | undefined
    if (hap === undefined) return
    const profile = hap.getModuleJsonOpt()
    const permission = 'ohos.permission.MANAGE_SCREEN_TIME_GUARD'
    profile.module.requestPermissions = (profile.module.requestPermissions ?? []).filter((p) => p.name !== permission)
    if (guarded) profile.module.requestPermissions.push({ name: permission })
    // 守护扩展依赖 Screen Time Guard Kit,同样只在 guard product 声明;源文件在 src/guard 源集。
    const extensionName = 'TimeGuardExtAbility'
    profile.module.extensionAbilities = (profile.module.extensionAbilities ?? []).filter((e) => e.name !== extensionName)
    if (guarded) {
      profile.module.extensionAbilities.push({
        name: extensionName,
        type: 'screenTimeGuard',
        srcEntry: './ets/timeguard/TimeGuardExtAbility.ets',
        exported: false,
        skills: [{ actions: ['action.ohos.timeGuard.listener'] }],
      })
    }
    hap.setModuleJsonOpt(profile)
  })
})

export default {
  system: appTasks,
  plugins: [],
}
