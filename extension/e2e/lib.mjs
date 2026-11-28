// 端到端测试的公共工具:启动带扩展的 Chrome、本地测试站点、轮询等待、步骤输出。
import fs from 'node:fs'
import http from 'node:http'
import os from 'node:os'
import path from 'node:path'
import puppeteer from 'puppeteer-core'

// 正式版 Chrome 137 起不再支持 --load-extension,所以用 puppeteer 的 enableExtensions(走 CDP 安装)。
const DEFAULT_CHROME = '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome'

export const sleep = (ms) => new Promise((r) => setTimeout(r, ms))

/** 轮询直到 fn 返回真值,超时抛错 */
export async function waitFor(fn, { timeout = 15000, interval = 150, label = '条件' } = {}) {
  const start = Date.now()
  let last
  while (Date.now() - start < timeout) {
    try {
      last = await fn()
      if (last) return last
    } catch (err) {
      last = err
    }
    await sleep(interval)
  }
  throw new Error(`等待超时:${label}(最后结果:${last instanceof Error ? last.message : JSON.stringify(last)})`)
}

/** 本地测试站点:按 Host 头返回不同内容,*.localhost 在 Chrome 里天然解析到本机 */
export async function startSite() {
  const server = http.createServer((req, res) => {
    const host = (req.headers.host ?? '').split(':')[0]
    res.setHeader('content-type', 'text/html; charset=utf-8')
    res.end(
      `<!doctype html><meta charset="utf-8"><title>${host}</title>` +
        `<h1 id="hello">hello ${host}</h1><p id="path">${req.url}</p>` +
        `<a id="to-a" href="http://focus-a.localhost:${server.address().port}/from-link">去 A</a>`,
    )
  })
  await new Promise((r) => server.listen(0, '127.0.0.1', r))
  const port = server.address().port
  return { port, url: (host, p = '/') => `http://${host}.localhost:${port}${p}`, close: () => server.close() }
}

/** 启动带扩展的 Chrome,返回浏览器、扩展 ID 和 Service Worker 执行环境 */
export async function launch(extensionDir) {
  const executablePath = process.env.CHROME_PATH ?? DEFAULT_CHROME
  if (!fs.existsSync(executablePath)) throw new Error(`找不到 Chrome:${executablePath},可以用 CHROME_PATH 指定`)
  if (!fs.existsSync(path.join(extensionDir, 'manifest.json'))) throw new Error(`没有构建产物:${extensionDir}`)
  const userDataDir = fs.mkdtempSync(path.join(os.tmpdir(), 'attention-e2e-'))
  const browser = await puppeteer.launch({
    executablePath,
    headless: true,
    userDataDir,
    enableExtensions: [extensionDir],
    args: [
      '--no-first-run',
      '--no-default-browser-check',
      '--window-size=1200,800',
      // 界面语言默认跟随浏览器,断言都按中文写,所以固定浏览器为中文
      '--lang=zh-CN',
    ],
  })
  const swTarget = await browser.waitForTarget((t) => t.type() === 'service_worker' && t.url().endsWith('/background.js'), {
    timeout: 20000,
  })
  const extId = new URL(swTarget.url()).host
  const worker = await swTarget.worker()
  return { browser, extId, worker, ext: (p) => `chrome-extension://${extId}/${p}`, userDataDir }
}

/** 新开一个页面并收集页面错误 */
export async function newPage(browser, errors) {
  const page = await browser.newPage()
  await page.setViewport({ width: 1200, height: 800 })
  page.on('pageerror', (err) => errors.push(`pageerror ${page.url()}: ${err.message}`))
  page.on('console', (msg) => {
    if (msg.type() === 'error' && page.url().startsWith('chrome-extension://')) {
      errors.push(`console.error ${page.url()}: ${msg.text()}`)
    }
  })
  return page
}

/** 步骤记录器 */
export function createRunner() {
  const results = []
  return {
    results,
    async step(name, fn) {
      // 后面的步骤依赖前面的状态,出现失败后直接跳过,避免一连串无意义的报错
      if (results.some((r) => !r.ok)) return
      const t = Date.now()
      try {
        await fn()
        results.push({ name, ok: true })
        console.log(`  ✓ ${name} (${Date.now() - t}ms)`)
      } catch (err) {
        results.push({ name, ok: false, error: err })
        console.log(`  ✗ ${name}\n      ${err instanceof Error ? err.message : err}`)
      }
    },
    summary() {
      const failed = results.filter((r) => !r.ok)
      console.log(`\n${results.length - failed.length}/${results.length} 通过`)
      return failed.length === 0
    },
  }
}
