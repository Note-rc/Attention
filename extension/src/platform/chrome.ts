import { type Browser, browser } from 'wxt/browser'
import type { DnrRuleSpec, KV, NotifySpec, Platform, TabInfo } from '@/engine/types'

/** 唤醒闹钟的名称 */
export const WAKE_ALARM = 'wake'

/** 基于 storage.local 的键值存储 */
export const chromeKV: KV = {
  getMany: (keys) => browser.storage.local.get(keys),
  setMany: (items) => browser.storage.local.set(items),
}

/** 扩展内页面的完整地址(页面输出在扩展根目录,如 gate.html) */
function extensionUrl(path: string): string {
  return browser.runtime.getURL(`/${path}` as '/gate.html')
}

/** Chrome 平台适配:拦截规则、闹钟、标签页、通知和浮层注入 */
export const chromePlatform: Platform = {
  async setRedirectRules(rules: DnrRuleSpec[]) {
    const existing = await browser.declarativeNetRequest.getDynamicRules()
    await browser.declarativeNetRequest.updateDynamicRules({
      removeRuleIds: existing.map((r) => r.id),
      addRules: rules as unknown as Browser.declarativeNetRequest.Rule[],
    })
  },

  async scheduleWake(at: number | null) {
    await browser.alarms.clear(WAKE_ALARM)
    if (at !== null) await browser.alarms.create(WAKE_ALARM, { when: at })
  },

  async listTabs(): Promise<TabInfo[]> {
    const [tabs, focused] = await Promise.all([
      browser.tabs.query({}),
      browser.windows.getLastFocused().catch(() => undefined),
    ])
    return tabs
      .filter((t): t is typeof t & { id: number } => t.id !== undefined)
      .map((t) => ({
        id: t.id,
        url: t.url,
        active: t.active,
        windowFocused: focused ? focused.focused === true && focused.id === t.windowId : undefined,
        audible: t.audible === true,
      }))
  },

  async navigateTab(tabId: number, url: string) {
    await browser.tabs.update(tabId, { url })
  },

  async sendToTab(tabId: number, message: unknown) {
    await browser.tabs.sendMessage(tabId, message).catch(() => undefined)
  },

  async injectOverlay(tabId: number) {
    await browser.scripting
      .executeScript({ target: { tabId }, files: ['/content-scripts/overlay.js'] })
      .catch(() => undefined)
  },

  async notify(spec: NotifySpec) {
    await browser.notifications.create(spec.id, {
      type: 'basic',
      iconUrl: browser.runtime.getURL('/icon/128.png'),
      title: spec.title,
      message: spec.message,
      buttons: spec.buttons?.map((title) => ({ title })),
      requireInteraction: true,
    })
  },

  async clearNotify(id: string) {
    await browser.notifications.clear(id).catch(() => undefined)
  },

  async focusTab(tabId: number) {
    const tab = await browser.tabs.update(tabId, { active: true }).catch(() => undefined)
    if (tab?.windowId !== undefined) {
      await browser.windows.update(tab.windowId, { focused: true }).catch(() => undefined)
    }
  },

  async isScreenLocked(): Promise<boolean> {
    const state = await browser.idle.queryState(60).catch(() => 'active')
    return state === 'locked'
  },

  extensionUrl,
}
