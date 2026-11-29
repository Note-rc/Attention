import type { GuardRule, RuleRuntime, Session, Settings } from '@/core/types'

/**
 * rules: 全部规则(含已删除的墓碑)
 * runtime: 各规则的运行态,以规则 ID 为键
 * sessions: 已结束的历史会话
 * settings: 全局设置
 * deviceId: 当前设备标识
 */
export interface AppState {
  rules: GuardRule[]
  runtime: Record<string, RuleRuntime>
  sessions: Session[]
  settings: Settings
  deviceId: string
}

/**
 * getMany: 按键批量读取
 * setMany: 批量写入
 */
export interface KV {
  getMany(keys: string[]): Promise<Record<string, unknown>>
  setMany(items: Record<string, unknown>): Promise<void>
}

/**
 * id: 标签页 ID
 * url: 标签页地址(没有主机权限时为空)
 * active: 是否是所在窗口的当前标签页
 * windowFocused: 所在窗口是否有焦点
 * audible: 是否正在发声(后台播放音乐或视频也算在使用)
 */
export interface TabInfo {
  id: number
  url?: string
  active: boolean
  windowFocused?: boolean
  audible?: boolean
}

/**
 * id: 拦截规则编号(1 起递增)
 * priority: 优先级
 * action: 动作(重定向或放行)
 * condition: 匹配条件
 */
export interface DnrRuleSpec {
  id: number
  priority: number
  action: { type: 'redirect'; redirect: { regexSubstitution: string } } | { type: 'allow' }
  condition: { requestDomains: string[]; regexFilter: string; resourceTypes: ['main_frame'] }
}

/**
 * id: 通知标识
 * title: 通知标题
 * message: 通知正文
 * buttons: 按钮文案
 */
export interface NotifySpec {
  id: string
  title: string
  message: string
  buttons?: string[]
}

/**
 * setRedirectRules: 整体替换动态拦截规则
 * scheduleWake: 设置下一次唤醒时间,传空表示取消
 * listTabs: 列出所有标签页
 * navigateTab: 把标签页导航到指定地址
 * sendToTab: 向标签页里的内容脚本发消息(失败应静默)
 * injectOverlay: 向标签页注入浮层脚本(重复注入应是幂等的,失败应静默)
 * notify: 弹出系统通知
 * clearNotify: 清除已发出的系统通知(失败应静默)
 * focusTab: 聚焦到指定标签页及其所在窗口(失败应静默)
 * extensionUrl: 把扩展内路径转成完整地址
 * isScreenLocked: 系统是否处于锁屏状态(未提供时按未锁屏算)
 */
export interface Platform {
  setRedirectRules(rules: DnrRuleSpec[]): Promise<void>
  scheduleWake(at: number | null): Promise<void>
  listTabs(): Promise<TabInfo[]>
  navigateTab(tabId: number, url: string): Promise<void>
  sendToTab(tabId: number, message: unknown): Promise<void>
  injectOverlay(tabId: number): Promise<void>
  notify(spec: NotifySpec): Promise<void>
  clearNotify(id: string): Promise<void>
  focusTab(tabId: number): Promise<void>
  extensionUrl(path: string): string
  isScreenLocked?(): Promise<boolean>
}

/**
 * store: 键值存储
 * platform: 平台适配
 * now: 当前时间戳
 * uuid: 生成 UUID
 * tzOffsetMin: 当前时区相对 UTC 的偏移分钟数
 */
export interface EngineDeps {
  store: KV
  platform: Platform
  now: () => number
  uuid: () => string
  tzOffsetMin: () => number
}
