import { GuardBinding } from '@focusgate/core'

// soft 产物(默认 target)使用的占位实现:不接入 Screen Time Guard Kit,没有系统级拦截。
// guard target 在 entry/src/guard/ets/enforcer/ 下放有同路径同名文件,构建时覆盖这里,返回真实绑定。
// 两个文件只能依赖 @focusgate/core 和系统 Kit,不要互相用相对路径引用。

/**
 * 创建系统守护能力绑定;返回 undefined 表示本产物不具备该能力
 */
export function createGuardBinding(): GuardBinding | undefined {
  return undefined
}
