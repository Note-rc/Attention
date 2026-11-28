# 网站目标

适用于 `kind = 'web'` 的目标(Chrome 插件使用,以后 Android 浏览器检测复用匹配规则)。

## 规范化 normalizeWebInput(input)

把用户输入的网址或域名转成 `{ host, pathPrefix? }`,失败返回原因。

1. 去掉首尾空白,为空返回 `empty`。
2. 去掉开头的通配前缀 `*.`(默认就匹配全部子域),可带协议,如 `https://*.a.com`。
3. 若没有 `scheme://` 前缀,补 `https://`。
4. 用标准 URL 解析器解析,失败返回 `invalid`。
5. 协议不是 `http` 或 `https`,返回 `unsupported_scheme`(包括 `chrome://`、`chrome-extension://`、`file://`)。
6. 主机名转小写,去掉末尾的点,去掉开头的 `www.`;端口、用户信息、查询串、锚点全部忽略。
7. 主机名是 IPv4 或 IPv6 地址返回 `ip_not_supported`;不含 `.`(如 `localhost`、`abc`)返回 `invalid_host`。
8. 路径:路径为空或 `/` 则没有前缀;否则去掉末尾的 `/`,作为 `pathPrefix`(区分大小写,保留首个 `/`)。

国际化域名保持 URL 解析器输出的 punycode 形式。

## 匹配 matchUrl(url, target)

- 只处理 `http` 和 `https`。
- 主机:`hostname` 等于 `target.value`,或以 `.` + `target.value` 结尾(即默认匹配全部子域,`www.` 也包含在内)。
- 路径:没有 `pathPrefix` 则任何路径都匹配;有则要求 `pathname === pathPrefix` 或 `pathname` 以 `pathPrefix + '/'` 开头(按路径段匹配,`/shorts` 不匹配 `/shortsX`)。

## 优先级 specificity(target)

`pathPrefix ? (1 + pathPrefix.length) * 1000 + value.length : value.length`。一个 URL 同时匹配多个目标时,取优先级最高者所属的规则,比较顺序依次为:

- 带路径前缀的目标优先于不带的
- 路径前缀更长的优先(嵌套的路径,如 `/orgs/foo` 优先于 `/orgs`)
- 域名更长(更具体的子域)的优先

域名长度不超过 253,所以数值比较等价于上面的依次比较。范围重叠的两个目标(域名互为后缀、路径互为前缀)得分不可能相同,否则它们就是同一个目标(见重复检测)。

## 重复检测

目标唯一键相同(`web|host|pathPrefix`)视为重复。同一个键只能属于一条规则,添加时若已被别的规则占用,返回占用者的规则 ID。已删除(`deleted=true`)的规则不占用键;被禁用(`enabled=false`)的规则仍然占用。键不同但范围重叠(如 `youtube.com` 与 `youtube.com/shorts`)允许共存,按优先级解析。

## Chrome 拦截规则映射(declarativeNetRequest)

对每个启用且未删除的规则的每个 web 目标,按该规则当前状态生成一条动态规则,仅作用于 `main_frame`:

- **已锁定**(`lockedUntil > now`):重定向到 `blocked` 页,优先级 `1 + specificity`
- **有进行中会话**:放行(`allow`),优先级 `1 + specificity`
- **其他**:重定向到 `gate` 页,优先级 `1 + specificity`

三种动作的优先级相同,不给放行单独抬高。这样同一个地址只由“最具体的目标所属规则”决定,与 `resolveRuleForUrl` 的归属一致:范围大的规则(`youtube.com`)有会话时,范围小的规则(`youtube.com/shorts`、`music.youtube.com`)仍然按自己的状态守门或拦截。如果放行优先级更高,范围小的规则的守门和锁定会被范围大的规则的会话一并放过。

重定向的目标为 `chrome-extension://<id>/<页面>.html?rule=<规则ID>&url=\0`,`\0` 是正则整体匹配,即原始 URL(含它自带的查询串和锚点)。页面要从 `&url=` 之后的全部内容取回原始 URL,不能把它当普通查询参数解析。

条件使用 `requestDomains: [host]` 匹配域名及全部子域;`regexFilter` 对无路径前缀的目标为 `^https?://.*`,对有前缀的目标为 `^https?://[^/?#]*<转义后的前缀>([/?#].*)?$`。

每次状态变化后整体重建动态规则(先删后加,一次调用完成),不做增量。

### 兜底拦截(标签页地址变化时)

重定向规则只对经过浏览器网络栈的主框架导航生效,有两类情况漏掉:

- 网站注册了 Service Worker 并接管导航(如 `x.com`):重定向规则不会被触发,页面直接打开。
- 单页应用内部的跳转(`history.pushState`):根本不发网络请求。

所以引擎在标签页地址变化(`tabs.onUpdated` 带 `url`)时再核对一次:用 `resolveRuleForUrl` 找到该地址归属的规则,按与上面相同的映射处理——已锁定送去 `blocked` 页;有进行中会话放行;其他送去 `gate` 页。地址格式与重定向一致(`...?rule=<规则ID>&url=<原始地址>`)。排队执行时若标签页已经换了地址(比如重定向规则已生效),则不再导航。这是兜底,页面会先短暂加载再被带走;只在地址变化时触发,不会对已经打开且没有变化的标签页动手。
