import { StrategyPlan } from './GuardPlan'

// 系统守护能力(Screen Time Guard Kit)的最小抽象。
// 真实实现只存在于 guard 产物(entry/src/guard),因为该 Kit 需要 6.0.2(22) 及以上的 SDK 和企业 ACL;
// soft 产物里没有实现,core 里的规划与执行逻辑因此可以脱离系统在宿主机上测试。

/** 用户授权状态:init 未请求过,granted 已授权,denied 已拒绝 */
export type GuardAuthState = 'init' | 'granted' | 'denied'

/**
 * isSupported: 当前设备与 SDK 是否支持该能力(地区、隐私空间、应用分身、系统版本)
 * authState: 查询用户授权状态
 * requestAuth: 请求用户授权,context 为 UIAbility 上下文
 * pickApps: 打开系统应用选择页,selectedTokens 为预选的 token,返回用户最终选择的 token
 * setBlockedApps: 设置这些 token 的直接限制,并显式解除 managedTokens 中已不需要的限制
 * queryStrategies: 查询本应用已添加的全部守护策略,转换成统一的策略结构
 * addStrategy: 添加守护策略(添加后不会自动生效)
 * removeStrategy: 删除守护策略,运行中的策略会先被停止
 * startStrategy: 启动守护策略;策略已在运行时视为成功
 * stopStrategy: 停止守护策略;策略不存在时视为成功
 */
export interface GuardBinding {
  isSupported(): Promise<boolean>
  authState(): Promise<GuardAuthState>
  requestAuth(context: Object): Promise<void>
  pickApps(context: Object, selectedTokens: string[]): Promise<string[]>
  setBlockedApps(tokens: string[], managedTokens: string[]): Promise<void>
  queryStrategies(): Promise<StrategyPlan[]>
  addStrategy(strategy: StrategyPlan): Promise<void>
  removeStrategy(name: string): Promise<void>
  startStrategy(name: string): Promise<void>
  stopStrategy(name: string): Promise<void>
}
