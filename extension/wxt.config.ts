import { defineConfig } from 'wxt'

// 端到端构建(自动化里点不了“授予权限”的弹窗,所以直接声明主机权限):
//   WXT_E2E=1       声明 <all_urls>
//   WXT_E2E=narrow  只声明 focus-a.localhost,用来验证“发起页面没有权限时重定向是否生效”
// 正式构建只用 optional_host_permissions,添加网站时再向用户申请。
const e2e = process.env.WXT_E2E
const hostPermissions =
  e2e === 'narrow' ? ['*://*.focus-a.localhost/*'] : e2e === '1' ? ['<all_urls>'] : undefined

export default defineConfig({
  srcDir: 'src',
  outDir: e2e === 'narrow' ? '.output-e2e-narrow' : e2e === '1' ? '.output-e2e' : '.output',
  modules: ['@wxt-dev/module-react'],
  zip: { name: 'attention' },
  manifest: {
    // 名称和简介走 public/_locales 下的多语言文件(英文为默认,中文浏览器显示中文)
    default_locale: 'en',
    name: '__MSG_extName__',
    description: '__MSG_extDescription__',
    permissions: ['storage', 'alarms', 'declarativeNetRequestWithHostAccess', 'notifications', 'scripting', 'activeTab', 'idle'],
    ...(hostPermissions ? { host_permissions: hostPermissions } : { optional_host_permissions: ['<all_urls>'] }),
    web_accessible_resources: [
      {
        resources: ['gate.html', 'blocked.html'],
        matches: ['<all_urls>'],
      },
    ],
    action: { default_title: '__MSG_extName__' },
  },
})
