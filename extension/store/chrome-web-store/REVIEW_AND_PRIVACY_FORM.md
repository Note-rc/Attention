# Chrome Web Store 审核与隐私实践填写指南（Privacy Practices & Permissions）

> **重要提示**：Chrome Web Store 的人工审核主要以**英文**阅读权限理由与单一用途说明。下方每一项均已为你写成可直接复制粘贴的英文审核文案，并附带中文对照说明，内容与扩展源码逐一核对完全一致。

---

## 1. Single Purpose Description（单一用途说明）

直接粘贴以下英文：

```text
Attention helps users spend time intentionally on websites they choose to watch by showing a pause page before entry (to set a time limit or write a goal), tracking active time spent, prompting periodic goal check-ins, and stepping aside for a rest period when time is up.
```

> 中文对应：在用户打开自己指定关注的网站前，展示“先停一下”页面（限定时长或写下目标），仅统计实际使用时间，定时提醒回顾目标，并在时间到期后进入休息期。

---

## 2. Permission Justifications（逐项权限说明）

Chrome Web Store 后台会自动扫描 `manifest.json` 中的权限并要求逐一填写理由。以下是本扩展包含的全部权限与可直接粘贴的英文理由：

### `storage`
```text
Used exclusively via chrome.storage.local to persist user-created site rules, active session runtime state, local usage history (up to 90 days), notification settings, and interface language preference entirely on the user's device. No data is synced to external servers.
```

### `alarms`
```text
Used by the MV3 service worker to schedule exact wake-up events for timed session expirations, goal check-in intervals, leave grace-period expirations, and rest-period completions, since MV3 service workers can be terminated while idle.
```

### `declarativeNetRequestWithHostAccess`
```text
Used to dynamically register and update main_frame redirect rules strictly for user-selected domains (for which the user has explicitly granted host access). When no active session exists, matching navigations redirect to the local gate.html pause page; during a rest period, they redirect to blocked.html; during an active session, an allow rule permits normal browsing.
```

### `notifications`
```text
Used only when the user enables notifications and a goal check-in is due while the user is not currently viewing the target tab. The notification asks whether the goal is complete and lets the user respond ("Done" / "Not yet") or click to focus the tab.
```

### `scripting`
```text
Used via chrome.scripting.executeScript to inject the isolated overlay content script (content-scripts/overlay.js) on demand into tabs matching an active session. The overlay renders a minimal corner countdown pill and the in-page goal check-in modal inside a closed Shadow DOM. It is never registered globally at install time and never reads or transmits page content.
```

### `activeTab`
```text
Used only when the user clicks the extension's toolbar action popup, allowing the popup to read the active tab's hostname so the user can add the current website to a new or existing rule in one click without requiring the broad "tabs" permission.
```

### `idle`
```text
Used via chrome.idle.queryState and chrome.idle.onStateChanged to detect when the operating system screen is locked, so active session timers pause while the user is away from the computer and resume (or end after the grace period) when unlocked.
```

### Host Permissions / `optional_host_permissions` (`<all_urls>`)
> 如果后台询问为什么在 `optional_host_permissions` 中声明 `<all_urls>`，粘贴以下说明：

```text
Users can add any distracting website they choose to watch (such as video sites, news sites, or social networks). Rather than requesting broad host_permissions at install time, the extension declares "<all_urls>" strictly under optional_host_permissions and calls chrome.permissions.request({ origins: ["*://*.<domain>/*"] }) on a direct user click only for the exact domains the user saves or enables. This enables per-site declarativeNetRequest redirects, active-tab usage tracking limited to user-chosen domains, and on-demand overlay injection without accessing any other website.
```

---

## 3. Remote Code（远程代码声明）

- **Are you using remote code?** → 选择 **`No, I am not using remote code`**
- **核查依据**：所有 JS/CSS 均由 Vite + WXT 打包在本地安装包内，无外部 `<script>`、无 `eval()` / `new Function()`、无任何网络请求（`fetch` / `XMLHttpRequest` / `WebSocket` 数量均为 0）。

---

## 4. Data Usage Disclosures（数据使用披露勾选）

在 Chrome Web Store 的 **Privacy Practices → Data Usage** 页面：

1. **What user data do you plan to collect from users now or in the future?**
   - **全部不勾选**（不要勾选任何数据类型，页面会自动显示为 "This developer declares that your data is not being collected or used"）。
   - **依据说明**：根据 Chrome Web Store 政策，"Collection" 指数据离开用户设备并被传输给开发者或第三方。本扩展仅在浏览器本机 `chrome.storage.local` 读写用户自行配置的规则、目标文本与统计，没有任何外发网络请求，因此属于**不收集任何用户数据**。
2. **Certify compliance with the Chrome Web Store Developer Program Policies（3 项必选合规承诺）**：
   - [x] I do not sell or transfer user data to third parties, outside of the approved use cases
   - [x] I do not use or transfer user data for purposes that are unrelated to my item's single purpose
   - [x] I do not use or transfer user data to determine creditworthiness or for lending purposes
3. **Privacy Policy URL**：
   - 填入你的公开隐私政策 URL（例如将 `docs/privacy-policy.md` 推上 GitHub 后填 `https://github.com/Note-rc/Attention/blob/main/docs/privacy-policy.md`）。

---

## 5. Notes for Reviewer（给审核员的测试说明 — 可选但强烈推荐填写）

在 Chrome Web Store 提交审核时的 **Testing instructions / Additional notes** 中填入以下英文，可大幅降低误拒率并加快审核速度：

```text
Thank you for reviewing Attention!

1. Privacy & Permissions:
   - No login or account is required. The extension makes zero network requests and stores all data locally in chrome.storage.local.
   - No host permissions are requested on install. Host access is requested per-domain only when the user saves or enables a rule.

2. Quick Walkthrough to Verify Core Functionality:
   a) Click the Attention toolbar icon -> click "Manage rules" (opens options.html).
   b) Click "Add your first rule", pick a preset (e.g., "+ YouTube") or enter any http/https domain (e.g., "example.com"), keep default mode "Choose each time", and click "Save".
   c) Approve the Chrome optional host permission prompt for that specific domain.
   d) Open that domain in a new tab -> you are redirected to the local pause page (gate.html).
   e) Test "Bring a goal" (type a 4+ character goal and click "Start") or "Set a time" (pick a duration, e.g., 5 min, and click "Start, spend 5 min").
   f) You are taken to the website with a small non-intrusive countdown pill in the bottom-right corner. Switching tabs or locking the screen pauses the timer.
   g) When a timed session expires, the tab navigates to the rest page (blocked.html).
   h) Visit the "Stats" tab in options.html to view local usage stats, or "Settings" to switch between English / Chinese and test local JSON export/import.
```
