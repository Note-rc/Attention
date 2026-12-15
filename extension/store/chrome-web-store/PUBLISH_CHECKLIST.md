# Chrome Web Store 上架交付清单（v1.0.0）

本目录集中整理了 **注意力（Attention）v1.0.0** 上架 Chrome Web Store 所需的全部打包产物、视觉素材与审核文案。

---

## 一、上传产物与文件位置

| 用途 | 文件路径 | 规格核对 |
| --- | --- | --- |
| **扩展上传包（ZIP）** | `extension/.output/attention-1.0.0-chrome.zip` | Manifest V3，约 141 KB，已通过 `unzip -tq` 完整性校验 |
| **商店图标（推荐）** | `extension/store/chrome-web-store/assets/icon-store-128.png` | `128×128` PNG（含 Chrome Web Store 规范要求的 16px 透明留白与 96×96 居中主图形） |
| **商店图标（满版备选）** | `extension/public/icon/128.png` | `128×128` 满版圆角图标 |
| **简体中文商店截图（5 张）** | `extension/store/chrome-web-store/assets/screenshots-zh/01~05-*.png` | 全部 `1280×800`，24-bit RGB 无透明通道，基于真实扩展页面渲染 |
| **英文商店截图（5 张）** | `extension/store/chrome-web-store/assets/screenshots-en/01~05-*.png` | 全部 `1280×800`，24-bit RGB 无透明通道，基于真实扩展页面渲染 |
| **小号宣传图（Small Promo Tile）** | `extension/store/chrome-web-store/assets/promo/promo-small-440x280-en.png`（及 `-zh.png`） | `440×280`，24-bit RGB 无透明通道 |
| **大图横幅（Marquee Promo Tile）** | `extension/store/chrome-web-store/assets/promo/promo-marquee-1400x560-en.png`（及 `-zh.png`） | `1400×560`，24-bit RGB 无透明通道 |
| **中英双语商店文案** | `extension/store/chrome-web-store/LISTING.md` | 名称、简介、详述、分类、v1.0.0 更新日志 |
| **权限说明与隐私表单指南** | `extension/store/chrome-web-store/REVIEW_AND_PRIVACY_FORM.md` | 单一用途、全部 8 项权限英文说明、数据披露选项、审核员测试步骤 |
| **隐私政策原文（可公开链接）** | `docs/privacy-policy.md` | 中英双语完整隐私政策，推送到 GitHub 即可直接作为 Privacy Policy URL |

---

## 二、上架前最后 4 步自检

1. **填写开发者联系邮箱并公开隐私政策**
   - 打开 `docs/privacy-policy.md`，将底部 `[请替换为你的开发者联系邮箱]` 替换为你的真实联系邮箱。
   - 推送到公开 GitHub 仓库（或部署为 GitHub Pages），在浏览器无痕窗口确认隐私政策链接可直接打开访问。
2. **确认扩展显示名称（可选）**
   - 当前 `manifest.json` 对应名称为英文 `Attention`、中文 `注意力`，简洁克制。
   - 如希望提升搜索曝光，可在 `extension/public/_locales/*/messages.json` 中加上短副标题（如 `Attention — Pause Before Distracting Sites`），修改后在 `extension/` 目录重新运行 `pnpm zip` 即可。
3. **注册并登录 Chrome Web Store Developer Dashboard**
   - 地址：https://chrome.google.com/webstore/devconsole
   - 首次注册需支付一次性 \$5 开发者注册费，并完成账户邮箱验证（Account 页填写 Contact Email）。
4. **按标签页依次填写并提交审核**
   - **Package**：上传 `extension/.output/attention-1.0.0-chrome.zip`
   - **Store Listing**：
     - 默认语言（English）：粘贴 `LISTING.md` 英文详细说明，上传 `icon-store-128.png`、`screenshots-en/` 5 张截图、`promo-small-440x280-en.png`、`promo-marquee-1400x560-en.png`
     - 点击「Add language」添加 `Chinese (Simplified)`：粘贴 `LISTING.md` 中文详细说明，上传 `screenshots-zh/` 5 张截图
     - Category 选 `Productivity`
   - **Privacy Practices**：对照 `REVIEW_AND_PRIVACY_FORM.md` 逐项粘贴 Single Purpose 与全部权限理由，选择不使用远程代码，不勾选数据收集，勾选 3 项合规承诺，填入 Privacy Policy URL
   - **Distribution**：选择公开（Public）及发布地区，点击 **Submit for review**

---

## 三、后续发版复用命令

```bash
cd extension
pnpm compile   # TypeScript 类型检查
pnpm test      # 运行单元测试
pnpm zip       # 生成 .output/attention-<version>-chrome.zip
```
