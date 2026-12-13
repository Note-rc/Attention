# 注意力（Attention）· Chrome 扩展

打开容易走神的网站前，先定好时长或写下目标；时间到了页面收起，把注意力收回来。数据只保存在本机，支持中英双语。

跨端行为规范见 [`docs/spec`](../docs/spec/README.md)。本目录是 Chrome（Manifest V3）实现，用 [WXT](https://wxt.dev/) + React 构建。

## 功能概览

- **守门（Gate）**：打开受控网站前选择「定时长」或「带目标」
- **浮层**：会话中显示剩余时间 / 回头看提醒；离开页面时暂停计时
- **收起（Blocked）**：到期或休息期拦截页面
- **规则**：按域名（可含子路径）配置模式、时长档位、休息与严格程度
- **统计**：本机会话历史汇总
- **备份**：设置页导出 / 导入 JSON，便于换浏览器迁移

权限策略：正式包只用 `optional_host_permissions: <all_urls>`，添加网站时按域名向用户申请；不在安装时索要全部网站访问权。

## 开发

需要 Node.js 与 [pnpm](https://pnpm.io/)。

```bash
cd extension
pnpm install
pnpm dev          # 开发模式，加载 .output/chrome-mv3-dev
pnpm test         # 单元测试（含跨端 test-vectors）
pnpm compile      # TypeScript 检查
pnpm build        # 正式构建 → .output/chrome-mv3
pnpm zip          # 构建并打 zip，可直接上传 Chrome 网上应用店
```

端到端（需本机 Chrome，会临时声明主机权限）：

```bash
pnpm e2e          # 主流程冒烟 + 截图
pnpm e2e:sw       # Service Worker 相关
pnpm e2e:initiator
```

在 Chrome 打开 `chrome://extensions` → 开发者模式 →「加载已解压的扩展程序」，选 `.output/chrome-mv3`（或 `chrome-mv3-dev`）。

## 目录结构

```
extension/
  src/core/           # 与跨端共享的状态机、合并、目标匹配
  src/engine/         # Chrome 引擎：存储、DNR、路由、消息
  src/entrypoints/    # background / popup / options / gate / blocked / overlay
  src/i18n/           # 界面文案（zh / en）
  public/_locales/    # 扩展名与简介的浏览器本地化
  public/icon/        # 16–128 图标（可用 scripts/gen-icons.mjs 重生成）
  e2e/                # Puppeteer 冒烟与商店参考截图
  tests/              # Vitest
```

## 上架 Chrome 网上应用店

商店素材与文案草稿在 [`store/`](./store/)：

| 路径 | 用途 |
|------|------|
| [`store/privacy.html`](./store/privacy.html) | 隐私政策（需托管为可公网访问的 URL） |
| [`store/listing.md`](./store/listing.md) | 名称、简介、权限说明、隐私勾选建议 |
| [`store/icon-128.png`](./store/icon-128.png) | 商店图标 |
| [`store/screenshots/`](./store/screenshots/) | 5 张 1280×800 截图 |

当前版本：`package.json` → **1.0.0**。打包：`pnpm zip`（勿用 `WXT_E2E` 构建上传）。

### 你还需要手动完成

1. **注册开发者账号**（约 $5）：[Developer Dashboard](https://chrome.google.com/webstore/devconsole)
2. **托管隐私政策**：把 `store/`（至少 `privacy.html` + `icon-128.png`）放到 GitHub Pages / 个人站点，把得到的 **https URL** 填进商店 Privacy 字段  
3. **上传 zip + 图标 + 截图**，按 `store/listing.md` 粘贴文案与权限说明，完成内容分级与支持邮箱  
4. **自测**：干净配置走一遍「添加网站 → 授权 → Gate → 会话 → 到期」；`pnpm test` / `pnpm compile` 通过后再提交

说明：现有截图来自 e2e（含 `*.localhost` 测试域名）。审核一般可接受；若被要求更贴近真实场景，用真实站点名重跑 `pnpm e2e` 后再执行 `node store/prepare-screenshots.mjs` 重新出图。

### 官方文档

- [上架流程](https://developer.chrome.com/docs/webstore/publish)
- [Listing 与图片规格](https://developer.chrome.com/docs/webstore/images)
- [隐私与用户数据](https://developer.chrome.com/docs/webstore/program-policies/privacy)
- [权限与排查](https://developer.chrome.com/docs/webstore/troubleshooting)

## 许可与定位

本扩展是「帮你自己收拢注意力」的工具，不是家长控制：用户可随时在 `chrome://extensions` 停用或卸载。决定权始终在使用者。
