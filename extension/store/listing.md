# Chrome 网上应用店文案草稿

上传 zip 后，在 Developer Dashboard 粘贴下列内容（可按审核反馈微调）。

## 名称

- 英文：`Attention`
- 中文：`注意力`

## 简短说明（≤132 字符）

**English**

```
Attention is scarce. Before sites that pull you in, write what you’re here to do—then get a gentle check-in to stay on track.
```

**中文**

```
注意力是稀缺资源。打开容易走神的网站前，先写下这次要做什么；过一会儿轻轻问你一句“做完了吗”，帮你把注意力收回来。
```

## 详细说明

**English**

```
Attention helps you spend attention on purpose.

Before opening sites you choose (YouTube, social feeds, news, etc.), you pause for a moment and write what you’re here to do. While you’re on the page, a small countdown shows when the next check-in is due; while you’re away, it pauses. When it’s time, a quick “Done yet?” keeps you honest—if you keep answering “not yet”, it gently suggests stepping away and ends the session after 10 in a row. Nothing is ever locked.

Features
• Gate before selected sites: write a goal and pick a check-in interval
• On-page overlay with a countdown to the next check-in
• Periodic “Done yet?” prompts, with a gentle nudge to leave when you’re stuck
• Per-site rules (host and optional path), bilingual UI (English / 中文)
• Stats and local JSON export/import for backup

Privacy
Rules, goals, and history stay on this device only. No account. No analytics backend. Host access is requested only for sites you add.
```

**中文**

```
「注意力」帮你把注意力花在有意的地方。

打开你自己选中的网站（视频、社交、资讯等）之前，先停一下，写下这次要做什么。停留期间页面角落有个小倒计时，提示下一次回头看；离开页面时计时暂停。到点会轻轻问一句“做完了吗”，连续回答“还没”时建议你先离开，连续 10 次会自动结束本次会话。不会锁定任何内容。

功能
• 打开前守门：写下目标，选择回头看的间隔
• 页面浮层：下一次回头看的倒计时
• 定期询问“做完了吗”，卡住时建议先离开
• 按网站（域名，可选路径）配置规则；中英界面
• 本机统计；JSON 导出/导入备份

隐私
规则、目标与历史只保存在本机。无需账号，无远程分析。仅在你添加网站时申请该站点的访问权限。
```

## 单一用途（Privacy → Single purpose）

```
Help the user set an intention before opening self-selected distracting websites, then check in periodically so attention stays on that intention.
```

中文备忘：

```
帮助用户在打开自选的分心网站前先设定意图，并定期回头询问，让注意力留在这个意图上。
```

## 分类

Productivity

## 权限说明（粘贴到仪表盘）

| Permission | Justification |
|------------|---------------|
| `storage` | Save rules, session state, history, and settings on this device. |
| `alarms` | Wake the extension for check-ins and leave-grace handling. |
| `declarativeNetRequestWithHostAccess` | Redirect navigations on user-authorized sites to the gate page. |
| `notifications` | Optional reminders when a goal check-in is due and the user is not on the site. |
| `scripting` | Inject the session overlay on authorized tabs. |
| `activeTab` | Let the popup act on the current tab when the user clicks the extension. |
| `idle` | Detect leave/return so time away does not count toward the session. |
| Host permission (optional `<all_urls>`) | Requested per site when the user adds it—not granted at install—so gating works only for chosen hosts. |

## 上传文件

| 文件 | 用途 |
|------|------|
| `pnpm zip` 产物 | 扩展包 |
| `store/icon-128.png` | 商店图标 |
| `store/screenshots/01–05-*.png` | 商店截图（1280×800） |
| 托管后的 `store/privacy.html` URL | Privacy policy |

## 隐私实践勾选建议

- 是否收集用户数据：**是**（本机存储规则/目标/浏览相关活动记录）
- 用于与扩展功能无关的目的：**否**
- 出售用户数据：**否**
- 用于信用评判等：**否**
- 远程传输个人身份信息：**否**
- 将「网站活动 / 用户活动」等与本机功能相关的项如实勾选，并注明仅本地存储
