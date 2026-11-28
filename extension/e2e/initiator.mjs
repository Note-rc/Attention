// 验证一个设计前提:declarativeNetRequestWithHostAccess 的重定向,
// 在“发起页面没有主机权限”时(从别的网站点链接进来)是否还生效。
// 前置:npm run build:e2e-narrow(只授予 focus-a.localhost 的主机权限);运行:npm run e2e:initiator
import path from 'node:path'
import { launch, newPage, sleep, startSite } from './lib.mjs'

const site = await startSite()
const { browser, ext } = await launch(path.resolve('.output-e2e-narrow/chrome-mv3'))
const errors = []
const page = await newPage(browser, errors)

const draft = {
  id: 'rule-a', name: 'A', enabled: true, mode: 'time',
  targets: [{ kind: 'web', value: 'focus-a.localhost', label: 'focus-a.localhost', addedAt: Date.now() }],
  defaultDurationMin: 15, durationOptionsMin: [5, 15], lockoutMin: 30, checkInIntervalMin: 15,
  graceLeaveSec: 60, maxNotDoneCount: 3, strictness: 'friction',
  deviceId: 'e2e', schemaVersion: 1, updatedAt: Date.now(), deleted: false,
}
await page.goto(ext('options.html'))
const saved = await page.evaluate((d) => chrome.runtime.sendMessage({ type: 'rule:save', draft: d }), draft)
console.log('规则已保存:', saved.ok)

const inGate = (url) => url.startsWith(ext('gate.html'))

// 对照组:地址栏直接访问(没有发起页面)
await page.goto(site.url('focus-a', '/direct'))
console.log('地址栏直接访问 focus-a  ->', inGate(page.url()) ? '被拦截(进入守门页)' : `没有拦截:${page.url()}`)

// 实验组:在没有权限的 focus-c 页面里点链接进入 focus-a
await page.goto(site.url('focus-c', '/'))
await Promise.all([page.waitForNavigation({ waitUntil: 'load' }).catch(() => {}), page.click('#to-a')])
await sleep(500)
console.log('从无权限的 focus-c 点链接进 focus-a ->', inGate(page.url()) ? '被拦截(进入守门页)' : `没有拦截:${page.url()}`)

await browser.close()
site.close()
