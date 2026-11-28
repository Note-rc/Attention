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
  manifest: {
    name: '专注守门人',
    description: '打开指定网站时先停一下:选择时间控制,或写下本次目标并定时检查是否完成。',
    permissions: ['storage', 'alarms', 'declarativeNetRequestWithHostAccess', 'notifications', 'scripting', 'activeTab'],
    ...(hostPermissions ? { host_permissions: hostPermissions } : { optional_host_permissions: ['<all_urls>'] }),
    web_accessible_resources: [
      {
        resources: ['gate.html', 'blocked.html'],
        matches: ['<all_urls>'],
      },
    ],
    action: { default_title: '专注守门人' },
  },
})
