import { useCallback, useEffect, useState } from 'react'
import { browser } from 'wxt/browser'

// 拦截要用 declarativeNetRequest 重定向,需要对受控网站有主机权限。
// 只按域名申请(含子域名),不申请全部网站。端到端实验(e2e/initiator.mjs)确认过:
// 只授权受控域名时,从别的网站点链接进来同样会被重定向。

/** 域名对应的权限匹配模式,连同子域名 */
export function originOf(host: string): string {
  return `*://*.${host}/*`
}

/**
 * 申请主机权限。必须直接在点击事件里调用(用户手势),且前面不能有 await。
 * 已经授权过的会直接返回 true,不会再弹窗。
 */
export function requestHostAccess(hosts: string[]): Promise<boolean> {
  if (hosts.length === 0) return Promise.resolve(true)
  return browser.permissions.request({ origins: hosts.map(originOf) })
}

/** 在已启用的规则里,还没拿到主机权限的域名(没有权限时拦截不会生效) */
export function useMissingHosts(hosts: string[]): string[] {
  const [missing, setMissing] = useState<string[]>([])
  const key = [...new Set(hosts)].sort().join(',')

  const check = useCallback(async () => {
    const list = key === '' ? [] : key.split(',')
    const results = await Promise.all(
      list.map(async (h) => ((await browser.permissions.contains({ origins: [originOf(h)] })) ? null : h)),
    )
    setMissing(results.filter((h): h is string => h !== null))
  }, [key])

  useEffect(() => {
    void check()
    browser.permissions.onAdded.addListener(check)
    browser.permissions.onRemoved.addListener(check)
    return () => {
      browser.permissions.onAdded.removeListener(check)
      browser.permissions.onRemoved.removeListener(check)
    }
  }, [check])

  return missing
}
