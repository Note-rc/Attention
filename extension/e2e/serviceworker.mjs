// 端到端:受控网站带 Service Worker 时(如 x.com),重定向规则不会被触发,
// 需要靠标签页地址变化时的兜底拦截把页面送去守门页。
// 前置:npm run build:e2e;运行:npm run e2e:sw
import assert from 'node:assert/strict'
import http from 'node:http'
import path from 'node:path'
import { createRunner, launch, newPage, sleep, waitFor } from './lib.mjs'

const EXT_DIR = path.resolve('.output-e2e/chrome-mv3')

// 域名第一段决定 Service Worker 的行为:
//   nosw     不处理导航
//   swpass   接管导航,但把请求原样转发到网络
//   swcache  接管导航,直接返回缓存的页面(不经过网络,类似离线优先的单页应用)
const SW = `
const mode = self.location.hostname.split('.')[0]
self.addEventListener('install', () => self.skipWaiting())
self.addEventListener('activate', (e) => e.waitUntil(self.clients.claim()))
self.addEventListener('fetch', (e) => {
  if (e.request.mode !== 'navigate') return
  if (mode === 'swpass') e.respondWith(fetch(e.request))
  if (mode === 'swcache') e.respondWith(new Response('<!doctype html><title>cached</title><h1>cached shell</h1>', { headers: { 'content-type': 'text/html' } }))
})
`

const server = http.createServer((req, res) => {
  if (req.url === '/sw.js') {
    res.setHeader('content-type', 'text/javascript')
    return res.end(SW)
  }
  res.setHeader('content-type', 'text/html; charset=utf-8')
  res.end(`<!doctype html><title>${req.headers.host}</title><h1>live page</h1><script>navigator.serviceWorker.register('/sw.js')</script>`)
})
await new Promise((r) => server.listen(0, '127.0.0.1', r))
const port = server.address().port
const url = (h) => `http://${h}.localhost:${port}/`
const hosts = ['nosw', 'swpass', 'swcache']

const errors = []
const { browser, ext } = await launch(EXT_DIR)
const { step, summary } = createRunner()
const page = await newPage(browser, errors)

await step('先让三个站点的 Service Worker 接管页面', async () => {
  for (const h of hosts) {
    await page.goto(url(h))
    await page.evaluate(() => navigator.serviceWorker.ready.then(() => true))
    await page.reload()
    assert.equal(await page.evaluate(() => !!navigator.serviceWorker.controller), true, `${h} 没有被接管`)
  }
})

await step('用界面添加一条包含这三个站点的规则', async () => {
  await page.goto(ext('options.html'))
  await page.click('::-p-text(添加第一条规则)')
  await page.waitForSelector('.modal')
  for (const h of hosts) {
    await page.type('.modal input[placeholder^="输入网址"]', `${h}.localhost`)
    await page.click('.modal button[aria-label="添加网站"]')
    await sleep(150)
  }
  await page.click('.modal ::-p-text(宽松)')
  await page.click('.modal .btn-primary')
  await page.waitForSelector('.modal', { hidden: true })
  await sleep(800)
})

for (const h of hosts) {
  await step(`${h}:打开后进入守门页,并保留原始网址`, async () => {
    const p = await newPage(browser, errors)
    await p.goto(url(h), { waitUntil: 'load', timeout: 8000 }).catch(() => undefined)
    const href = await waitFor(() => (p.url().includes('/gate.html') ? p.url() : null), {
      timeout: 8000,
      label: `${h} 进入守门页`,
    })
    assert.ok(href.endsWith(`&url=${url(h)}`), href)
    await p.close()
  })
}

await browser.close()
server.close()
if (errors.length) console.log('\n页面错误:\n' + errors.join('\n'))
process.exit(summary() && errors.length === 0 ? 0 : 1)
