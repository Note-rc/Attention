# Privacy Policy — Attention (注意力)

**Effective Date:** December 10, 2026  
**Applies to:** Attention Browser Extension (Chrome Web Store)

---

## Summary (English)

**Attention** ("the Extension") is designed to help you spend your attention intentionally on websites you choose to watch. **Your data stays strictly on your own device.**

- **No data collection:** We do not collect, transmit, store on external servers, sell, or share any personal information, browsing history, goals, rules, or usage statistics.
- **No analytics or tracking:** The Extension contains no third-party analytics, advertising SDKs, telemetry, or external network requests.
- **No remote code:** All code is packaged locally inside the Extension.

### 1. Data Stored Locally on Your Device

All data created by you is stored exclusively in your browser's local storage (`chrome.storage.local`) and never leaves your device unless you manually export a backup file:

- **Rules:** Rule names, the website domains and optional URL path prefixes you add, and your preferences (mode, duration options, rest period, look-back interval, leave grace period, and strictness).
- **Session State & History:** Timestamps of your sessions, matched domain/path, the goal text you enter in "Bring a goal" mode, check-in responses, and active duration. History is automatically pruned locally (kept up to 90 days or 3,000 sessions).
- **Local Preferences:** Notification toggle, interface language preference, and a randomly generated local identifier (`deviceId`, UUID v4) used solely to merge records cleanly if you manually export and import backup files between browsers.

### 2. Website Permissions

- The Extension declares `optional_host_permissions` instead of broad install-time site access.
- Access is requested **only for the specific domains you explicitly add** to your rules (for example, `*://*.youtube.com/*`) when you save or enable a rule.
- On websites you add, the Extension only:
  1. Redirects top-level page loads to its local pause page (`gate.html`) or rest page (`blocked.html`) using Chrome's `declarativeNetRequest` API.
  2. Injects a minimal, isolated in-page countdown badge and goal check-in dialog (`overlay.js`) while an active session is running.
- The Extension does **not** read, scrape, or transmit the contents of any webpage you visit.

### 3. Data Export, Import, and Deletion

- **Export / Import:** You may manually export your rules and session history as a local `.json` file from Settings and import it into another browser. These files are saved directly to your device and are never uploaded anywhere.
- **Deletion:** You can delete individual rules in the Extension at any time, revoke site permissions in Chrome's extension settings, or uninstall the Extension to permanently erase all locally stored data.

### 4. Children's Privacy

Because the Extension does not collect or transmit any personal information from any user, it does not knowingly collect personal information from children.

### 5. Changes to This Policy

If future versions introduce optional features that change how data is handled (such as opt-in cloud sync), this Privacy Policy will be updated before those features are released, and the effective date above will be revised.

### 6. Contact

If you have questions about this Privacy Policy or the Extension, please reach out via:

- **GitHub Issues:** https://github.com/Note-rc/Attention/issues
- **Email:** `[请替换为你的开发者联系邮箱 / Replace with your support email]`

---

## 隐私政策（简体中文）

**生效日期：** 2026 年 12 月 10 日  
**适用范围：** 注意力（Attention）浏览器扩展（Chrome Web Store）

**注意力（Attention）** 是一款帮你收拢注意力、有意识地使用网页的工具。**你的所有数据只保存在你自己的设备本地，不会上传到任何服务器。**

- **零数据收集：** 我们不收集、不传输、不在任何外部服务器存储、也不向第三方出售或共享你的个人信息、浏览记录、目标内容、规则配置或统计数据。
- **零统计与追踪：** 扩展内不包含任何第三方统计 SDK、广告代码、遥测上报或后台网络请求。
- **零远程代码：** 扩展的所有代码均完整打包在本地安装包中，不加载任何远程脚本。

### 1. 仅保存在本机的数据

你在使用过程中产生的数据全部通过浏览器本地存储接口（`chrome.storage.local`）保存在当前设备中，除非你主动点击「导出数据」，否则不会离开本机：

- **规则配置：** 你创建的规则名称、添加的网站域名及可选路径前缀、以及对应的时长、休息期、回头看间隔与约束力度设置。
- **会话与历史统计：** 会话的开始/结束时间、触发的网站域名/路径、你在「带着目标」模式下填写的目标文案、回头看回答记录与实际使用时长。历史记录仅在本地保留（最多保留 90 天或 3,000 条，超出自动清理）。
- **本机偏好：** 通知提醒开关、界面语言偏好，以及一个随机生成的本地设备标识（`deviceId`，UUID v4，仅用于你手动导入/导出 JSON 备份文件时的数据合并去重，绝不对外发送）。

### 2. 网站权限说明

- 本扩展采用按需授权（`optional_host_permissions`），安装时不请求访问所有网站的权限。
- 只有当你主动把某个网站加入规则并点击保存或启用时，浏览器才会弹窗向你申请该特定域名的访问权限（例如 `*://*.bilibili.com/*`）。
- 在你授权的网站上，扩展仅用于：
  1. 通过 Chrome 原生 `declarativeNetRequest` 接口，在打开主页面时先跳转到本地的「先停一下」页面或「休息」页面；
  2. 在会话进行期间，按需注入轻量的页面右下角倒计时角标与「目标完成了吗？」询问浮层。
- 扩展**不会**读取、抓取或上传你浏览的任何网页正文内容。

### 3. 数据导出、迁移与删除

- **导出与导入：** 你可以在「设置 → 备份与迁移」中手动将数据导出为本地 `.json` 文件，并在其他浏览器中导入。文件仅保存在你本地磁盘，不经过任何服务器。
- **删除数据：** 你随时可以在扩展内删除规则、在 Chrome 扩展管理页撤销单个网站权限，或直接卸载扩展以彻底清除全部本地数据。

### 4. 政策更新与联系方式

如果未来版本新增需要联网的可选功能（如用户主动开启的云同步），我们将在上线前更新本隐私政策并清晰告知。

如有任何隐私相关问题，欢迎通过以下方式联系：

- **GitHub Issues：** https://github.com/Note-rc/Attention/issues
- **联系邮箱：** `[请替换为你的开发者联系邮箱]`
