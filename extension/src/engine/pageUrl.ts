// gate / blocked 页面的地址约定:
//   <页面>?rule=<规则ID>[&其他参数]&url=<原始地址>
// 原始地址必须放在最后,并且不做编码:declarativeNetRequest 的 \0 会把整个原始 URL
// (含它自带的查询串和锚点)原样替换进来,页面要从 `&url=` 之后取回全部内容。

export type PageName = 'gate' | 'blocked'

export function buildPageUrl(
  base: string,
  ruleId: string,
  targetUrl: string,
  extra: Record<string, string> = {},
): string {
  const params = new URLSearchParams({ rule: ruleId, ...extra })
  return `${base}?${params.toString()}&url=${targetUrl}`
}

/**
 * ruleId: 规则 ID
 * url: 原始地址
 * extra: 其他查询参数
 */
export interface PageParams {
  ruleId: string | null
  url: string
  extra: URLSearchParams
}

/**
 * 只放行 http(s) 地址,其他一律返回 null。
 * gate / blocked 页面是 web_accessible_resources,任何网页都能构造链接指向它们,
 * 所以跳转前必须校验,否则 javascript: 之类的地址会在扩展页面里执行。
 */
export function safeHttpUrl(raw: string): string | null {
  try {
    const u = new URL(raw)
    return u.protocol === 'http:' || u.protocol === 'https:' ? u.href : null
  } catch {
    return null
  }
}

export function parsePageParams(href: string): PageParams {
  const marker = '&url='
  const i = href.indexOf(marker)
  const head = i >= 0 ? href.slice(0, i) : href
  const url = i >= 0 ? href.slice(i + marker.length) : ''
  const extra = new URL(head).searchParams
  const ruleId = extra.get('rule')
  extra.delete('rule')
  return { ruleId, url, extra }
}
