import { StrictMode, type ReactElement } from 'react'
import ReactDOM from 'react-dom/client'
import { getLocale, localeReady } from '@/i18n'

/**
 * 把页面挂到 #root 上。要等语言偏好读完再渲染,否则会先闪一下默认语言。
 * title: 页面标题,在语言确定之后才能取,所以用函数传入
 */
export async function mount(app: ReactElement, title?: () => string): Promise<void> {
  await localeReady
  document.documentElement.lang = getLocale() === 'zh' ? 'zh-CN' : 'en'
  if (title) document.title = title()
  ReactDOM.createRoot(document.getElementById('root') as HTMLElement).render(<StrictMode>{app}</StrictMode>)
}
