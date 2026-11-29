import { guardService, appPicker } from '@kit.ScreenTimeGuardKit'
import { common } from '@kit.AbilityKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { GuardAuthState, GuardBinding, StrategyKind, StrategyPlan } from '@focusgate/core'

// guard 产物里的真实绑定,覆盖 entry/src/main/ets/enforcer/GuardBindingFactory.ets。
// 需要 ohos.permission.MANAGE_SCREEN_TIME_GUARD(见 entry/src/guard/module.json5)、企业 ACL 与用户授权。
// 只依赖 @focusgate/core 和系统 Kit,不要用相对路径引用 main 源集的文件。

/** 添加时策略名已存在 */
const ERR_STRATEGY_NAME_ALREADY_EXIST: number = 1019000005
/** 策略不存在 */
const ERR_NONEXISTENT_STRATEGY: number = 1019000006
/** 策略已经在执行 */
const ERR_STRATEGY_ALREADY_EXECUTED: number = 1019000007

function codeOf(err: Error): number {
  return (err as BusinessError).code
}

function toTimeStrategyType(kind: StrategyKind): guardService.TimeStrategyType {
  if (kind === 'startEnd') return guardService.TimeStrategyType.START_END_TIME_TYPE
  if (kind === 'inclusiveDuration') return guardService.TimeStrategyType.INCLUSIVE_DURATION_TYPE
  return guardService.TimeStrategyType.TOTAL_DURATION_TYPE
}

function toGuardStrategy(plan: StrategyPlan): guardService.GuardStrategy {
  const time: guardService.TimeStrategy = {
    type: toTimeStrategyType(plan.kind),
    repeat: [],
  }
  if (plan.kind === 'startEnd') {
    time.startTime = plan.startTime
    time.endTime = plan.endTime
  } else {
    time.totalDuration = plan.totalDurationMin
  }
  const info: guardService.AppInfo = { appTokens: plan.tokens }
  const strategy: guardService.GuardStrategy = {
    name: plan.name,
    timeStrategy: time,
    appInfo: info,
    appRestrictionType:
      plan.restriction === 'trustlist'
        ? guardService.RestrictionType.TRUSTLIST_TYPE
        : guardService.RestrictionType.BLOCKLIST_TYPE,
  }
  return strategy
}

function toStrategyPlan(g: guardService.GuardStrategy): StrategyPlan {
  const t = g.timeStrategy
  let kind: StrategyKind = 'totalDuration'
  if (t.type === guardService.TimeStrategyType.START_END_TIME_TYPE) kind = 'startEnd'
  else if (t.type === guardService.TimeStrategyType.INCLUSIVE_DURATION_TYPE) kind = 'inclusiveDuration'
  const plan: StrategyPlan = {
    name: g.name,
    kind: kind,
    restriction: g.appRestrictionType === guardService.RestrictionType.TRUSTLIST_TYPE ? 'trustlist' : 'blocklist',
    tokens: g.appInfo.appTokens,
  }
  if (kind === 'startEnd') {
    plan.startTime = t.startTime
    plan.endTime = t.endTime
  } else {
    plan.totalDurationMin = t.totalDuration
  }
  return plan
}

class KitGuardBinding implements GuardBinding {
  async isSupported(): Promise<boolean> {
    if (!canIUse('SystemCapability.ScreenTimeGuard.GuardService')) return false
    try {
      // 能查到授权状态,说明权限、地区、隐私空间等前置条件都满足
      await guardService.getUserAuthStatus()
      return true
    } catch (err) {
      return false
    }
  }

  async authState(): Promise<GuardAuthState> {
    const status = await guardService.getUserAuthStatus()
    if (status === guardService.AuthStatus.AUTH_GRANTED) return 'granted'
    if (status === guardService.AuthStatus.AUTH_DENIED) return 'denied'
    return 'init'
  }

  async requestAuth(context: Object): Promise<void> {
    await guardService.requestUserAuth(context as common.UIAbilityContext)
  }

  async pickApps(context: Object, selectedTokens: string[]): Promise<string[]> {
    const info: guardService.AppInfo = { appTokens: selectedTokens }
    return await appPicker.startAppPicker(context as common.Context, info)
  }

  async setBlockedApps(tokens: string[]): Promise<void> {
    // 全局覆盖式设置;空数组的黑名单等于不限制任何应用
    const info: guardService.AppInfo = { appTokens: tokens }
    await guardService.setAppsRestriction(info, guardService.RestrictionType.BLOCKLIST_TYPE)
  }

  async queryStrategies(): Promise<StrategyPlan[]> {
    const list = await guardService.queryGuardStrategies()
    const plans: StrategyPlan[] = []
    for (const g of list) {
      plans.push(toStrategyPlan(g))
    }
    return plans
  }

  async addStrategy(strategy: StrategyPlan): Promise<void> {
    const guard = toGuardStrategy(strategy)
    try {
      await guardService.addGuardStrategy(guard)
    } catch (err) {
      if (codeOf(err) !== ERR_STRATEGY_NAME_ALREADY_EXIST) throw err
      // 查询到的现状不完整时同名策略可能仍在,按更新处理
      await guardService.updateGuardStrategy(strategy.name, guard)
    }
  }

  async removeStrategy(name: string): Promise<void> {
    try {
      await guardService.removeGuardStrategy(name)
    } catch (err) {
      if (codeOf(err) !== ERR_NONEXISTENT_STRATEGY) throw err
    }
  }

  async startStrategy(name: string): Promise<void> {
    try {
      await guardService.startGuardStrategy(name)
    } catch (err) {
      if (codeOf(err) !== ERR_STRATEGY_ALREADY_EXECUTED) throw err
    }
  }
}

/**
 * 创建系统守护能力绑定
 */
export function createGuardBinding(): GuardBinding | undefined {
  return new KitGuardBinding()
}
