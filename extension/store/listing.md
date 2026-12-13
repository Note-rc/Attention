# Chrome 网上应用店文案草稿

上传 zip 后，在 Developer Dashboard 粘贴下列内容（可按审核反馈微调）。

## 名称

- 英文：`Attention`
- 中文：`注意力`

## 简短说明（≤132 字符）

**English**

```
Attention is scarce. Before sites that pull you in, set a time or write a goal—then reclaim focus when time’s up.
```

**中文**

```
注意力是稀缺资源。打开容易走神的网站前，先定时长或写下目标；时间到了收起页面，把注意力收回来。
```

## 详细说明

**English**

```
Attention helps you spend attention on purpose.

Before opening sites you choose (YouTube, social feeds, news, etc.), you pause for a moment: pick a duration, or write what you’re here to do. While you’re away, the timer pauses. When time’s up—or during a rest period—the page is set aside so you can return to what matters.

Features
• Gate before selected sites: set a time or bring a goal
• On-page overlay with remaining time and check-ins
• Rest period after time’s up, with optional emergency unlock limits
• Per-site rules (host and optional path), bilingual UI (English / 中文)
• Stats and local JSON export/import for backup

Privacy
Rules, goals, and history stay on this device only. No account. No analytics backend. Host access is requested only for sites you add.
```

**中文**

```
「注意力」帮你把注意力花在有意的地方。

打开你自己选中的网站（视频、社交、资讯等）之前，先停一下：选一个时长，或写下这次要做什么。离开页面时计时暂停；时间到了或在休息期，页面会收起，方便你回到手头的事。

功能
• 打开前守门：定时长或带目标
• 页面浮层：剩余时间与回头看
• 到期后休息；可配置紧急解锁次数
• 按网站（域名，可选路径）配置规则；中英界面
• 本机统计；JSON 导出/导入备份

隐私
规则、目标与历史只保存在本机。无需账号，无远程分析。仅在你添加网站时申请该站点的访问权限。
```

## 单一用途（Privacy → Single purpose）

```
Help the user set an intention and time limit before opening self-selected distracting websites, then set those sites aside when time is up.
```

中文备忘：

```
帮助用户在打开自选的分心网站前设定意图与时长，并在到期后暂时收起这些网站。
```

## 分类

Productivity

## 权限说明（粘贴到仪表盘）

| Permission | Justification |
|------------|---------------|
| `storage` | Save rules, session state, history, and settings on this device. |
| `alarms` | Wake the extension for expiry, check-ins, and rest-period handling. |
| `declarativeNetRequestWithHostAccess` | Redirect navigations on user-authorized sites to the gate or blocked page. |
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
