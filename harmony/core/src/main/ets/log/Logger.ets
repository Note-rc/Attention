// 诊断日志接口(纯逻辑)。core 与 entry 只依赖这个接口:默认是什么都不做的 NOOP_LOGGER,
// 真机上由 entry 提供"写文件 + hilog"的实现,单元测试可以传记录用的实现。
// 约定:日志里不写用户输入的目标文字,也不写应用 token 全文,排查问题只需要时间线与状态。

/** 日志级别:D 调试 / I 信息 / W 警告 / E 错误 */
export type LogLevel = 'D' | 'I' | 'W' | 'E'

/**
 * level: 日志级别
 * tag: 模块标签,如 app / enforcer / ext
 * message: 单行消息(换行会被替换),不得包含目标文字等用户输入
 */
export interface Logger {
  log(level: LogLevel, tag: string, message: string): void
}

/** 什么都不做的日志实现,作为所有可选日志参数的默认值 */
export class NoopLogger implements Logger {
  log(_level: LogLevel, _tag: string, _message: string): void {
    // 不记录
  }
}

export const NOOP_LOGGER: Logger = new NoopLogger()

/**
 * 记录调试日志
 * logger: 日志实现
 * tag: 模块标签
 * message: 消息
 */
export function logD(logger: Logger, tag: string, message: string): void {
  logger.log('D', tag, message)
}

/**
 * 记录信息日志
 * logger: 日志实现
 * tag: 模块标签
 * message: 消息
 */
export function logI(logger: Logger, tag: string, message: string): void {
  logger.log('I', tag, message)
}

/**
 * 记录警告日志
 * logger: 日志实现
 * tag: 模块标签
 * message: 消息
 */
export function logW(logger: Logger, tag: string, message: string): void {
  logger.log('W', tag, message)
}

/**
 * 记录错误日志
 * logger: 日志实现
 * tag: 模块标签
 * message: 消息
 */
export function logE(logger: Logger, tag: string, message: string): void {
  logger.log('E', tag, message)
}
