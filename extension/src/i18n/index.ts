import { en } from './locales/en'
import { zh, type MsgKey } from './locales/zh'

// 界面多语言:中文 / 英文。页面、弹窗、内容脚本和 Service Worker 共用这一份。
// 语言默认跟随浏览器界面语言(中文系浏览器用中文,其余用英文),也可以在设置页里手动指定。
// 这里不引入 wxt/browser,直接读 globalThis.chrome,这样单元测试(Node)里也能加载。

export type { MsgKey }

/** 界面语言 */
export type Locale = 'zh' | 'en'

/** 语言偏好:auto 跟随浏览器,其余为手动指定 */
export type LocalePref = 'auto' | Locale

/** 偏好保存在 storage.local 里的键(只是本设备的界面偏好,不进规则数据,也不参与导入导出) */
export const LOCALE_STORAGE_KEY = 'uiLocale'

const DICTS: Record<Locale, Record<MsgKey, string>> = { zh, en }

/**
 * i18n: 浏览器的国际化接口,取界面语言
 * storage: 本地存储
 */
interface ChromeLike {
  i18n?: { getUILanguage?: () => string }
  storage?: {
    local?: {
      get: (keys: string) => Promise<Record<string, unknown>>
      set: (items: Record<string, unknown>) => Promise<void>
    }
    onChanged?: {
      addListener: (listener: (changes: Record<string, { newValue?: unknown }>, area: string) => void) => void
    }
  }
}

const chromeApi = (): ChromeLike | undefined => (globalThis as { chrome?: ChromeLike }).chrome

/** 浏览器界面语言,取不到时用 navigator.language */
function uiLanguage(): string {
  try {
    const fromBrowser = chromeApi()?.i18n?.getUILanguage?.()
    if (fromBrowser) return fromBrowser
  } catch {
    // 忽略,退回 navigator
  }
  return typeof navigator !== 'undefined' ? (navigator.language ?? '') : ''
}

/** 按偏好和浏览器语言得出实际使用的语言:zh 开头算中文,其余都用英文 */
export function resolveLocale(pref: LocalePref, language: string): Locale {
  if (pref !== 'auto') return pref
  return /^zh(?![a-z])/i.test(language) ? 'zh' : 'en'
}

const isPref = (v: unknown): v is LocalePref => v === 'auto' || v === 'zh' || v === 'en'

let pref: LocalePref = 'auto'
let current: Locale = resolveLocale('auto', uiLanguage())

/** 当前界面语言 */
export function getLocale(): Locale {
  return current
}

/** 当前语言偏好 */
export function getLocalePref(): LocalePref {
  return pref
}

/** 直接设置语言偏好(只改内存,不落盘),测试和初始化时用 */
export function setLocalePref(next: LocalePref): void {
  pref = next
  current = resolveLocale(next, uiLanguage())
}

/** 设置语言(只改内存,不落盘),测试里固定语言时用 */
export function setLocale(locale: Locale): void {
  setLocalePref(locale)
}

/** 某个键在当前语言里是否有文案 */
export function hasKey(key: string): key is MsgKey {
  return key in DICTS[current]
}

/** 取文案,{name} 占位符用 params 替换,缺少的占位符替换成空串 */
export function t(key: MsgKey, params?: Record<string, string | number>): string {
  const text = DICTS[current][key]
  if (!params) return text
  return text.replace(/\{(\w+)\}/g, (_, name: string) => (name in params ? String(params[name]) : ''))
}

/** 读取已保存的偏好并监听变化。页面、内容脚本、Service Worker 启动时各调用一次 */
export function initLocale(): Promise<void> {
  const local = chromeApi()?.storage?.local
  if (!local) return Promise.resolve()
  chromeApi()?.storage?.onChanged?.addListener((changes, area) => {
    const change = changes[LOCALE_STORAGE_KEY]
    if (area === 'local' && change) setLocalePref(isPref(change.newValue) ? change.newValue : 'auto')
  })
  return local
    .get(LOCALE_STORAGE_KEY)
    .then((raw) => {
      const saved = raw[LOCALE_STORAGE_KEY]
      if (isPref(saved)) setLocalePref(saved)
    })
    .catch(() => undefined)
}

/** 保存语言偏好 */
export async function saveLocalePref(next: LocalePref): Promise<void> {
  setLocalePref(next)
  await chromeApi()?.storage?.local?.set({ [LOCALE_STORAGE_KEY]: next })
}

/** 本上下文的语言偏好读取完成。Service Worker、内容脚本、页面在需要文案之前等它即可 */
export const localeReady: Promise<void> = initLocale()
