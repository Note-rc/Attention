// 仅用于宿主机测试真实绑定层,不进入 HAP。
export const calls: string[] = []
export const strategies = new Map<string, any>()
export const direct = new Set<string>()
export const guardService = {
  AuthStatus: { AUTH_GRANTED: 0, AUTH_DENIED: 1 },
  TimeStrategyType: { START_END_TIME_TYPE: 1, TOTAL_DURATION_TYPE: 2, INCLUSIVE_DURATION_TYPE: 3 },
  RestrictionType: { TRUSTLIST_TYPE: 1, BLOCKLIST_TYPE: 2 },
  async getUserAuthStatus() { return 0 },
  async requestUserAuth() {},
  async queryGuardStrategies() { return [...strategies.values()] },
  async addGuardStrategy(s: any) { strategies.set(s.name, s); calls.push('add') },
  async updateGuardStrategy(name: string, s: any) { strategies.set(name, s) },
  async startGuardStrategy(name: string) { calls.push(`start:${name}`) },
  async stopGuardStrategy(name: string) { calls.push(`stop:${name}`) },
  async removeGuardStrategy(name: string) { strategies.delete(name); calls.push(`remove:${name}`) },
  async setAppsRestriction(info: { appTokens: string[] }, type: number) {
    if (type !== 2) throw new Error('必须只限制所选应用')
    // 按追加而非覆盖模拟:空集合不会自动解除限制。
    info.appTokens.forEach(token => direct.add(token))
    calls.push(`set:${info.appTokens.join(',')}`)
  },
  async releaseAppsRestriction(info: { appTokens: string[] }, type: number) {
    if (type !== 2) throw new Error('必须只解除所选应用')
    // 与真机一致:批次里只要有一个 token 当前没有被限制,整批返回 401 且不解除任何一个。
    if (info.appTokens.some(token => !direct.has(token))) {
      calls.push(`release-fail:${info.appTokens.join(',')}`)
      throw Object.assign(new Error('Parameter error. There are no restrictions to be released.'), { code: 401 })
    }
    info.appTokens.forEach(token => direct.delete(token))
    calls.push(`release:${info.appTokens.join(',')}`)
  },
}
export const appPicker = { async startAppPicker() { return [] } }
export class TimeGuardExtensionAbility {}
