import { defineBackground } from 'wxt/utils/define-background'
import { browser } from 'wxt/browser'
import { Engine } from '@/engine/engine'
import type { Message } from '@/engine/messages'
import { handleMessage } from '@/engine/router'
import { WAKE_ALARM, chromeKV, chromePlatform } from '@/platform/chrome'

// Service Worker 随时可能被回收,所以不在内存里保存任何状态:
// 每个事件都交给引擎,引擎每次都从 storage 读取、结算、落盘。
export default defineBackground(() => {
  const engine = new Engine({
    store: chromeKV,
    platform: chromePlatform,
    now: () => Date.now(),
    uuid: () => crypto.randomUUID(),
    tzOffsetMin: () => -new Date().getTimezoneOffset(),
  })

  const safe = (task: Promise<unknown>) => {
    task.catch((err) => console.error('[Attention]', err))
  }

  // 每次启动都对账一遍:结算已到期的事件、重建拦截规则和闹钟
  safe(engine.init())
  browser.runtime.onInstalled.addListener(() => safe(engine.init()))
  browser.runtime.onStartup.addListener(() => safe(engine.init()))

  browser.alarms.onAlarm.addListener((alarm) => {
    if (alarm.name === WAKE_ALARM) safe(engine.tick())
  })

  // 标签页变化:同步“离开 / 返回”,给命中的标签页注入浮层。
  // 只有显示在眼前(当前标签页且窗口有焦点)或正在发声的标签页才算在使用,
  // 所以切换标签页、切换窗口焦点、开始或停止发声也要同步。
  browser.tabs.onUpdated.addListener((tabId, change) => {
    // 地址变了就再核对一次该不该拦:重定向规则拦不住由 Service Worker 接管的网站和单页应用内跳转
    if (change.url !== undefined) safe(engine.guardTab(tabId, change.url))
    if (change.url !== undefined || change.status === 'complete' || change.audible !== undefined) {
      safe(engine.tabsChanged())
    }
  })
  browser.tabs.onRemoved.addListener(() => safe(engine.tabsChanged()))
  browser.tabs.onReplaced.addListener(() => safe(engine.tabsChanged()))
  browser.tabs.onActivated.addListener(() => safe(engine.tabsChanged()))
  browser.windows.onFocusChanged.addListener(() => safe(engine.tabsChanged()))
  // 系统锁屏 / 唤醒:锁屏期间暂停计时(等同离开);唤醒后重新结算并拦截仍停留在受控页面的标签页
  browser.idle.onStateChanged.addListener(() => safe(engine.tabsChanged()))

  // 通知按钮:0 = 完成了,1 = 还没;点击通知正文则聚焦回对应标签页并刷新浮层
  browser.notifications.onButtonClicked.addListener((id, index) => {
    if (!id.startsWith('checkin:')) return
    const ruleId = id.slice('checkin:'.length)
    safe(engine.answer(ruleId, index === 0 ? 'done' : 'notYet'))
    safe(browser.notifications.clear(id))
  })
  browser.notifications.onClicked.addListener((id) => {
    if (!id.startsWith('checkin:')) return
    const ruleId = id.slice('checkin:'.length)
    safe(engine.openCheckInNotification(ruleId))
  })

  // 页面、内容脚本发来的命令
  browser.runtime.onMessage.addListener((message: Message, sender, sendResponse) => {
    handleMessage(engine, message, sender.tab?.id).then(sendResponse, (err) => {
      console.error('[Attention]', message.type, err)
      sendResponse({ ok: false, error: 'internal', detail: String(err) })
    })
    return true
  })
})
