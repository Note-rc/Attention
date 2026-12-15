# Chrome Web Store 上架文案（中英双语）

> **文案基调说明**：严格延续扩展内建的温和风格——「注意力是稀缺资源，要珍惜使用」。用「停一下、投入、回头看、收起、休息」替代「强硬拦截、惩罚、锁定」等压迫感表达。
>
> **字符限制参考（Chrome Web Store）**：
> - 扩展名称（Name）：最多 75 字符（且须与 `manifest.json` 对应语言保持一致）
> - 简介（Summary / Description）：最多 132 字符（直接取自 `manifest.json` 的 `description`）
> - 详细说明（Detailed Description）：最多 16,000 字符（纯文本，不支持 Markdown 语法；下方文案已按纯文本排好版，可直接整段复制粘贴）

---

## 一、中文商店信息（简体中文 `zh_CN`）

### 扩展名称（已写入 `_locales/zh_CN/messages.json`）
```text
注意力
```
> 若希望在 Chrome 应用店搜索中提高曝光，也可在发布前将 `public/_locales/zh_CN/messages.json` 中的 `extName` 调整为：`注意力 - 打开走神网站前先停一下`（15 字，保留品牌感同时自带搜索关键词；改完需重新执行 `pnpm zip`）。

### 一句话简介（已写入 `_locales/zh_CN/messages.json`，41 字 / 上限 132）
```text
注意力是稀缺资源,要珍惜使用。打开容易走神的网站前,先想想这次想花在哪、花多久。
```

### 详细说明（可直接复制粘贴至 Chrome Web Store 简体中文详情页）
```text
注意力是稀缺资源，要珍惜使用。

很多时候我们打开视频站、短视频或资讯社区，并不是真的想刷上一小时——只是顺手点开，回过神来时间已经溜走了。「注意力」不是冷冰冰的强硬封禁工具，它只在你推开那扇门前，轻轻拉你停一下：想清楚这次要做什么、值得花多久，再决定要不要进去。

【打开前先停一下，两种方式由你选】
• 带着目标：写下这次来是为了做什么（例如“查一个 CSS 布局问题，看完就关”），选好回头看的间隔。时间一到，页面上会弹出轻巧的询问：“目标完成了吗？”——做完了就收起，连续几次“还没”时会温和建议你先放下，并缩短提醒间隔。
• 限定时长：在开始前选好这次愿意投入的时间（如 5 / 10 / 15 / 30 分钟），本次不可临时续时。时间一到页面自然收起，把注意力还给手头的事。
• 每次再选：也可以让规则在每次打开时都同时提供两种方式，看当下场景自由决定。

【只算实际在用的时间】
• 切到别的标签页、切换窗口或电脑锁屏时，计时自动暂停，只计算你真正看在眼里（或正在播放声音）的时间。
• 离开后可设置宽限期：短时间切出去查个资料再回来接着算，超过宽限期未返回则会话自动结束。
• 页面右下角仅显示一个半透明的轻巧倒计时角标，不挡视线、不拦截鼠标点击。

【用完就收回，歇一歇再决定】
• 到点收起后可设置一段休息期，提醒自己站起来走走、喝口水，回到正事。
• 每条规则可单独设置休息期的约束力度：
  - 严格：休息期内不可提前使用
  - 冷静后可用：每天 1 次临时延用 5 分钟，需先深呼吸等待 10 秒再二次确认
  - 宽松：每天 3 次，急事可一键临时延用 5 分钟
• 如果回头看提醒触发时你不在目标标签页，支持用系统通知兜底提醒，点一下即可回答“完成了”或“还没”。

【按域名或子路径灵活配置】
• 内置 15 个常见网站预设（B 站、知乎、抖音、小红书、微博、YouTube、X / Twitter、Reddit、TikTok 等），点一下即可添加。
• 支持路径级精细规则：例如只对 youtube.com/shorts 生效，不影响在 YouTube 上正常看长教程。
• 点击浏览器工具栏图标，可随时查看当前会话倒计时与今日投入，还能一键把正在浏览的网站加入已有或新建规则。

【清晰投入统计，数据 100% 留在本机】
• 按「今天」「近 7 天」「近 30 天」查看进入次数、实际投入时长、每日柱状图以及各规则与具体网站的细分数据。
• 零账号注册、零后台服务器、零追踪统计：所有规则、目标文案与历史记录只保存在你的浏览器本地。
• 按需网站授权：安装时不索要全部网站权限，仅在你把某个网站加入规则时，才向浏览器申请该域名的访问权限。
• 支持一键导出 / 导入 JSON 备份文件，换电脑或跨浏览器迁移轻松搞定。
• 原生支持浅色 / 深色模式，支持中英双语自由切换。

【坦诚说明它的边界】
「注意力」是帮你收拢注意力的自律小工具，不是家长控制软件——决定权始终在你自己手中。规则只作用于主页面打开（地址栏、点击链接、刷新），不干扰其他网页内嵌的视频或子资源；如需在无痕窗口生效，可在 Chrome 扩展管理页手动开启“在无痕模式下启用”。
```

---

## 二、English Store Listing (`en` — Default Locale)

### Extension Name (in `_locales/en/messages.json`)
```text
Attention
```
> Optional SEO-friendly alternative (if you'd like better discoverability in CWS search, update `extName` in `public/_locales/en/messages.json` and re-run `pnpm zip`):
> `Attention — Pause Before Distracting Sites` (42 chars)

### Short Summary (in `_locales/en/messages.json`, 112 chars / max 132)
```text
Attention is scarce. Before opening sites that pull you in, decide what you're here for and how long it's worth.
```

### Detailed Description (Ready to paste into Chrome Web Store English listing)
```text
Attention is scarce. Spend it on purpose.

Most of the time we open video sites, short feeds, or social networks without planning to stay for an hour — a quick glance simply turns into an autopilot scroll. Attention isn't a harsh blocker built to fight you. It simply invites you to pause for a second before going in: decide what you're here to do, or how long it's worth, and step out cleanly when you're done.

PAUSE BEFORE YOU ENTER — TWO CALM MODES
• Bring a goal: Write down what you came to do (e.g., "Check the CSS Grid guide and close after") and pick a look-back interval. When it's time, a calm check-in asks: "Is your goal done?" If you answer "Not yet" several times in a row, it gently suggests setting it down and shortens the interval.
• Set a time: Choose how long you're willing to spend (e.g., 5, 10, 15, or 30 min) with no mid-session extensions. When time is up, the page steps aside so you can return to what matters.
• Choose each time: Let any rule offer both modes whenever you open a site.

PAY ONLY FOR ACTIVE TIME
• Switching tabs, losing window focus, or locking your screen automatically pauses the timer — only time you actually spend viewing (or listening to audio from) the site counts.
• Configure a leave grace period: step away briefly and resume where you left off, or let the session close automatically if you don't return.
• A subtle, click-through countdown pill sits quietly in the bottom-right corner without blocking your view.

REST & RECOVER WHEN TIME IS UP
• Optionally add a short rest period after time expires to take a breath and reset.
• Choose how firm each rule's rest period is:
  - Strict: No early access during a rest period
  - Pause first: Once a day, take a 10-second breath and confirm for 5 extra minutes
  - Relaxed: Up to 3 quick 5-minute passes per day when something genuinely comes up
• Optional system notifications let you answer goal check-ins even when you've switched to another tab.

FINE-GRAINED RULES & QUICK POPUP
• Built-in presets for 15 popular sites (YouTube, X/Twitter, Reddit, TikTok, Instagram, Netflix, Hacker News, Bilibili, Zhihu, and more).
• Path-level matching: watch youtube.com/shorts separately from the rest of youtube.com without getting in the way of tutorials or work.
• Open the toolbar popup to see active sessions, today's total spend, or add the current site to a rule in one click.

CLEAR INSIGHTS — 100% LOCAL & PRIVATE
• Review Today, Last 7 days, and Last 30 days with daily bars, per-rule and per-site breakdowns, and recent session logs.
• Zero accounts, zero servers, zero analytics: every rule, goal, and record stays strictly on your device.
• On-demand site permissions: Attention never asks for access to all websites on install — it only requests access for the specific domains you add.
• Export and import your data as a local JSON file anytime for easy backup or migration.
• Clean light & dark themes, with built-in English and Simplified Chinese support.

HONEST ABOUT ITS LIMITS
Attention is a personal focus companion, not parental control software — you are always in charge. Rules apply to top-level page navigations only (not embedded videos on other sites). To cover Incognito windows, enable "Allow in Incognito" in chrome://extensions.
```

---

## 三、分类、语言与基础字段建议

| Chrome Web Store 字段 | 建议填写值 |
| --- | --- |
| **Category（分类）** | `Productivity`（效率工具） / 若有细分可选 `Workflow & Planning` |
| **Language（默认语言）** | `English`（与 `manifest.json` 的 `default_locale: "en"` 一致），并在 Store Listing 中额外添加 `Chinese (Simplified)` 本地化页 |
| **Homepage URL（官网地址）** | `https://github.com/Note-rc/Attention`（确认仓库为公开状态后填写） |
| **Support URL（支持页）** | `https://github.com/Note-rc/Attention/issues` |
| **Privacy Policy URL（隐私政策）** | 将 `docs/privacy-policy.md` 推送至 GitHub 后，填写 `https://github.com/Note-rc/Attention/blob/main/docs/privacy-policy.md`（或开启 GitHub Pages 后填静态页面链接） |
| **Mature Content（成人内容）** | 不勾选（No） |
| **Pricing（定价）** | Free（免费） |

---

## 四、首版发布日志（Release Notes / What's New）

### 中文（v1.0.0）
```text
v1.0.0 首次发布
• 支持「带着目标」与「限定时长」两种停一下方式，也可按规则设置每次再选
• 仅计入实际使用时间（切走标签页、窗口失焦、锁屏自动暂停）
• 支持域名与子路径规则（如 youtube.com/shorts），内置 15 个常用网站预设
• 支持到期休息期与三种约束力度（严格 / 冷静后可用 / 宽松）
• 提供今天 / 近 7 天 / 近 30 天投入统计与本地 JSON 导入导出
• 支持浅色 / 深色模式及中英双语界面，数据 100% 本地存储
```

### English (v1.0.0)
```text
v1.0.0 Initial Release
• Two intentional pause modes: "Bring a goal" with periodic check-ins and "Set a time" with automatic page close
• Active-time-only tracking (automatically pauses when you switch tabs, unfocus the window, or lock your screen)
• Domain and path-prefix rules (e.g., youtube.com/shorts) plus 15 one-click site presets
• Rest periods after time-up with three firmness levels (Strict, Pause first, Relaxed)
• Today / 7-day / 30-day attention insights and local JSON backup export/import
• Automatic light & dark theme, English & Simplified Chinese UI, 100% local storage
```
