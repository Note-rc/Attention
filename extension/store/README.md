# Chrome 网上应用店素材

| 文件 | 说明 |
|------|------|
| `privacy.html` | 隐私政策（中英切换），需公网 HTTPS URL |
| `listing.md` | 商店文案、权限说明、隐私勾选建议 |
| `icon-128.png` | 商店图标 |
| `screenshots/*.png` | 五张 1280×800 截图 |
| `prepare-screenshots.mjs` | 从 `e2e/screenshots` 重新生成商店截图 |

## 托管隐私政策（任选其一）

仓库已推到 GitHub（`Note-rc/Attention`）后：

1. 打开仓库 **Settings → Pages**
2. Source 选 **Deploy from a branch**，Branch 选 `main`，Folder 选 `/ (root)`
3. 等待发布后，隐私政策地址为：  
   `https://note-rc.github.io/Attention/extension/store/privacy.html`  
   （若 GitHub 用户名大小写不同，以 Pages 实际域名为准）

也可把整个 `store/` 目录拷到任意静态托管（Vercel、Cloudflare Pages、个人域名）。

## 重新生成截图

```bash
cd extension
pnpm e2e
node store/prepare-screenshots.mjs
```
