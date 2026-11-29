// 端到端冒烟测试:真实 Chrome + 真实扩展 + 本地测试站点。
// 前置:npm run build:e2e;运行:npm run e2e
import assert from 'node:assert/strict'
import path from 'node:path'
import { createRunner, launch, newPage, sleep, startSite, waitFor } from './lib.mjs'

const EXT_DIR = path.resolve('.output-e2e/chrome-mv3')
const SHOTS = path.resolve('e2e/screenshots')
const errors = []

const site = await startSite()
const { browser, extId, worker, ext } = await launch(EXT_DIR)
const { step, summary } = createRunner()
console.log(`扩展 ID: ${extId},测试站点端口: ${site.port}\n`)

const A = (p = '/') => site.url('focus-a', p)
const B = (p = '/') => site.url('focus-b', p)
const shot = (page, name) => page.screenshot({ path: path.join(SHOTS, `${name}.png`) })
const textOf = (page) => page.evaluate(() => document.body.innerText)

/**
 * 等后台把此前触发的标签页事件(切换标签页、窗口焦点等)都处理完。
 * 引擎的操作是串行的,发一个 tick 并等到回应,就说明排在它前面的操作都已经落盘。
 * 测试里直接改存储前必须先等这个,否则可能被引擎稍后的写入覆盖。
 */
const quiesce = async () => {
  await sleep(300)
  await admin.evaluate(() => chrome.runtime.sendMessage({ type: 'page:tick' }))
}

/** 在 Service Worker 里读写存储、闹钟 */
const sw = {
  get: (key) => worker.evaluate(async (k) => (await chrome.storage.local.get(k))[k], key),
  dnr: () => worker.evaluate(() => chrome.declarativeNetRequest.getDynamicRules()),
  patchSession: async (ruleId, patch) => {
    await quiesce()
    await worker.evaluate(
      async (id, p) => {
        const { runtime } = await chrome.storage.local.get('runtime')
        Object.assign(runtime[id].session, p)
        await chrome.storage.local.set({ runtime })
      },
      ruleId,
      patch,
    )
  },
  alarmIn: (ms) => worker.evaluate((m) => chrome.alarms.create('wake', { when: Date.now() + m }), ms),
}

/** 点击浮层(shadow root)里包含指定文字的按钮 */
const shadowClick = (page, text) =>
  page.evaluate((t) => {
    const root = document.getElementById('__focus_gate_overlay__').shadowRoot
    const btn = [...root.querySelectorAll('button')].find((b) => b.textContent.includes(t) && b.offsetParent !== null || (b.textContent.includes(t) && getComputedStyle(b).display !== 'none'))
    if (!btn) throw new Error(`浮层里没有按钮:${t}`)
    btn.click()
  }, text)

/** 从扩展页面地址里取回原始网址(约定:放在 &url= 之后,不编码) */
const originalUrl = (href) => href.slice(href.indexOf('&url=') + 5)

const page = await newPage(browser, errors)
// 站点页面里没有 chrome.runtime,需要发消息时用这个扩展页面
const admin = await newPage(browser, errors)
await admin.goto(ext('options.html'))
await page.bringToFront()
let ruleA

console.log('配置')
await step('在设置页通过界面添加规则(含权限申请、网址规范化)', async () => {
  await page.goto(ext('options.html'))
  await page.click('::-p-text(添加第一条规则)')
  await page.waitForSelector('.modal')
  await page.click('.modal input[type="text"]', { count: 3 })
  await page.keyboard.type('测试站 A')
  await page.type('.modal input[placeholder^="输入网址"]', `http://FOCUS-A.localhost:${site.port}/`)
  await page.click('.modal button[aria-label="添加网站"]')
  await page.waitForSelector('.modal .target')
  assert.match(await page.$eval('.modal .target', (e) => e.textContent), /focus-a\.localhost/)
  await page.click('.modal ::-p-text(宽松)')
  await shot(page, '1-editor')
  await page.click('.modal .btn-primary')
  await page.waitForSelector('.modal', { hidden: true })
  const rules = await sw.get('rules')
  assert.equal(rules.length, 1)
  assert.equal(rules[0].targets[0].value, 'focus-a.localhost')
  assert.equal(rules[0].strictness, 'relaxed')
  ruleA = rules[0].id
})

await step('拦截规则已生成:重定向到守门页', async () => {
  const dnr = await sw.dnr()
  assert.equal(dnr.length, 1)
  assert.match(dnr[0].action.redirect.regexSubstitution, /gate\.html\?rule=.+&url=\\0$/)
  assert.deepEqual(dnr[0].condition.requestDomains, ['focus-a.localhost'])
})

await step('用界面再加一条“计划目标”规则(通过消息)', async () => {
  const draft = {
    id: 'rule-b', name: '目标站 B', enabled: true, mode: 'goal',
    targets: [{ kind: 'web', value: 'focus-b.localhost', label: 'focus-b.localhost', addedAt: Date.now() }],
    defaultDurationMin: 15, durationOptionsMin: [5, 15], lockoutMin: 0, checkInIntervalMin: 15,
    graceLeaveSec: 60, maxNotDoneCount: 1, strictness: 'friction',
    deviceId: 'e2e', schemaVersion: 1, updatedAt: Date.now(), deleted: false,
  }
  const res = await page.evaluate((d) => chrome.runtime.sendMessage({ type: 'rule:save', draft: d }), draft)
  assert.equal(res.ok, true, JSON.stringify(res))
  assert.equal((await sw.dnr()).length, 2)
})

console.log('\n时间控制')
await step('访问受控网站被重定向到守门页,原始地址(含查询串)完整保留', async () => {
  await page.goto(A('/hello?x=1&y=2'))
  const url = page.url()
  assert.ok(url.startsWith(ext('gate.html')), `没有进守门页:${url}`)
  assert.equal(originalUrl(url), A('/hello?x=1&y=2'))
  await page.waitForSelector('.chip')
  const text = await textOf(page)
  assert.match(text, /注意力花在哪/)
  assert.match(text, /测试站 A/)
  assert.match(text, /15 分钟/)
  await shot(page, '2-gate-ask')
})

await step('“每次询问”模式可以切换到计划目标并校验目标长度', async () => {
  await page.click('.seg ::-p-text(带着目标)')
  await page.waitForSelector('textarea')
  assert.equal(await page.$eval('.btn-primary', (b) => b.disabled), true)
  await page.type('textarea', '看')
  assert.equal(await page.$eval('.btn-primary', (b) => b.disabled), true)
  await page.click('.seg ::-p-text(限定时长)')
})

await step('选 5 分钟开始,放行并回到原地址', async () => {
  await page.click('.chip ::-p-text(5 分钟)')
  await page.click('.btn-primary')
  await waitFor(() => page.url() === A('/hello?x=1&y=2'), { label: '回到原地址' })
  await page.waitForSelector('#hello')
  assert.match(await textOf(page), /hello focus-a\.localhost/)
  const dnr = await sw.dnr()
  assert.ok(dnr.find((r) => r.action.type === 'allow'), '会话期间应放行')
  // 会话里记下是哪个网站触发的,统计按它展示
  const session = (await sw.get('runtime'))[ruleA].session
  assert.equal(session.targetValue, 'focus-a.localhost')
})

await step('会话期间重新访问同一网站不再被拦', async () => {
  await page.goto(A('/again'))
  assert.equal(page.url(), A('/again'))
})

await step('页面上出现倒计时浮层', async () => {
  await page.waitForSelector('#__focus_gate_overlay__', { timeout: 10000 })
  const badge = await page.waitForSelector('pierce/.badge', { visible: true })
  // 角标只有倒计时,没有别的文字和按钮
  assert.match(await badge.evaluate((e) => e.textContent), /^0[0-5]:\d\d$/)
  assert.equal(await badge.evaluate((e) => e.children.length), 0)
  // 不拦截鼠标:不会挡住页面上的操作
  assert.equal(await badge.evaluate((e) => getComputedStyle(e).pointerEvents), 'none')
  await shot(page, '3-overlay-time')
})

await step('弹窗里显示进行中的会话', async () => {
  const popup = await newPage(browser, errors)
  await popup.goto(ext('popup.html'))
  await popup.waitForSelector('.item')
  const text = await textOf(popup)
  assert.match(text, /测试站 A/)
  assert.match(text, /限定时长/)
  await shot(popup, '4-popup')
  await popup.close()
  await page.bringToFront()
})

await step('到期:闹钟唤醒后标签页被带到拦截页,规则切换为锁定', async () => {
  const when = 3000
  await sw.patchSession(ruleA, { deadlineAt: Date.now() + when })
  await sw.alarmIn(when)
  await waitFor(() => page.url().startsWith(ext('blocked.html')), { timeout: 20000, label: '被带到拦截页' })
  assert.equal(originalUrl(page.url()), A('/again'))
  await page.waitForSelector('.big-time')
  assert.match(await textOf(page), /歇一歇/)
  assert.match(await textOf(page), /回到正事/)
  await shot(page, '5-blocked')
  const dnr = await sw.dnr()
  assert.match(dnr.find((r) => r.condition.requestDomains[0] === 'focus-a.localhost').action.redirect.regexSubstitution, /blocked\.html/)
})

await step('锁定期内再次访问仍被拦截', async () => {
  await page.goto(A('/other'))
  assert.ok(page.url().startsWith(ext('blocked.html')), page.url())
})

await step('紧急解锁(宽松):点一下就放行 5 分钟,次数被记录', async () => {
  await page.click('::-p-text(确实有急事)')
  await waitFor(() => page.url() === A('/other'), { label: '解锁后回到原地址' })
  const rt = (await sw.get('runtime'))[ruleA]
  assert.equal(rt.emergencyUsed, 1)
  assert.equal(rt.session.emergency, true)
})

console.log('\n离开与返回')
await step('离开目标页面后记录离开时间,宽限期内回来则继续', async () => {
  await page.goto('about:blank')
  await waitFor(async () => (await sw.get('runtime'))[ruleA]?.session?.leftAt, { label: '记录离开' })
  await page.goto(A('/back'))
  assert.equal(page.url(), A('/back'))
  await waitFor(async () => (await sw.get('runtime'))[ruleA]?.session?.leftAt === undefined, { label: '清除离开标记' })
})

await step('目标页挂在后台(当前标签页换成别的)算离开,切回来继续', async () => {
  const other = await newPage(browser, errors) // 新标签页会成为当前标签页,目标页被挤到后台
  await waitFor(async () => (await sw.get('runtime'))[ruleA]?.session?.leftAt, { label: '后台标签页记录离开' })
  await other.close()
  await page.bringToFront()
  await waitFor(async () => (await sw.get('runtime'))[ruleA]?.session?.leftAt === undefined, { label: '切回来清除离开标记' })
})

console.log('\n路径前缀规则')
await step('只拦截 /shorts 下的页面,不误伤同站其他路径', async () => {
  const draft = {
    id: 'rule-c', name: '短视频 C', enabled: true, mode: 'time',
    targets: [{ kind: 'web', value: 'focus-c.localhost', pathPrefix: '/shorts', label: 'focus-c.localhost/shorts', addedAt: Date.now() }],
    defaultDurationMin: 5, durationOptionsMin: [5], lockoutMin: 0, checkInIntervalMin: 15,
    graceLeaveSec: 60, maxNotDoneCount: 3, strictness: 'relaxed',
    deviceId: 'e2e', schemaVersion: 1, updatedAt: Date.now(), deleted: false,
  }
  const res = await admin.evaluate((d) => chrome.runtime.sendMessage({ type: 'rule:save', draft: d }), draft)
  assert.equal(res.ok, true, JSON.stringify(res))
  const open = async (p) => {
    await page.goto(site.url('focus-c', p))
    return page.url().startsWith(ext('gate.html')) ? 'gate' : 'site'
  }
  assert.equal(await open('/'), 'site')
  assert.equal(await open('/watch?v=1'), 'site')
  assert.equal(await open('/shortsfoo'), 'site')
  assert.equal(await open('/shorts'), 'gate')
  assert.equal(await open('/shorts/abc?x=1'), 'gate')
  assert.equal(originalUrl(page.url()), site.url('focus-c', '/shorts/abc?x=1'))
})

await step('带 #片段 的地址经过重定向后片段仍然保留', async () => {
  await page.goto(site.url('focus-c', '/shorts/z?q=1#frag'))
  assert.ok(page.url().startsWith(ext('gate.html')), page.url())
  assert.equal(originalUrl(page.url()), site.url('focus-c', '/shorts/z?q=1#frag'))
})

await step('范围重叠:整站规则有会话时,/shorts 所属的更具体规则照样守门', async () => {
  const draft = {
    id: 'rule-e', name: '整站 E', enabled: true, mode: 'time',
    targets: [{ kind: 'web', value: 'focus-c.localhost', label: 'focus-c.localhost', addedAt: Date.now() }],
    defaultDurationMin: 5, durationOptionsMin: [5], lockoutMin: 0, checkInIntervalMin: 15,
    graceLeaveSec: 60, maxNotDoneCount: 3, strictness: 'relaxed',
    deviceId: 'e2e', schemaVersion: 1, updatedAt: Date.now(), deleted: false,
  }
  const saved = await admin.evaluate((d) => chrome.runtime.sendMessage({ type: 'rule:save', draft: d }), draft)
  assert.equal(saved.ok, true, JSON.stringify(saved))
  const started = await admin.evaluate(() => chrome.runtime.sendMessage({ type: 'session:startTime', ruleId: 'rule-e', durationMin: 5 }))
  assert.equal(started.ok, true, JSON.stringify(started))

  await page.goto(site.url('focus-c', '/shorts/abc'))
  assert.ok(page.url().startsWith(ext('gate.html')), `/shorts 没有被守门:${page.url()}`)
  assert.match(page.url(), /rule=rule-c&/)
  await page.goto(site.url('focus-c', '/watch?v=1'))
  assert.equal(page.url(), site.url('focus-c', '/watch?v=1'), '整站规则的会话期间,其他路径应放行')
})

console.log('\n计划目标')
await step('守门页写目标并开始', async () => {
  await page.goto(B('/work'))
  assert.ok(page.url().startsWith(ext('gate.html')), page.url())
  await page.waitForSelector('textarea')
  await page.type('textarea', '写完 e2e 测试脚本')
  await shot(page, '6-gate-goal')
  await page.click('.btn-primary')
  await waitFor(() => page.url() === B('/work'), { label: '回到原地址' })
  const rt = (await sw.get('runtime'))['rule-b']
  assert.equal(rt.session.goalText, '写完 e2e 测试脚本')
  assert.equal(rt.session.checkInIntervalMin, 15)
})

await step('浮层只显示下次询问的倒计时,目标和“已完成”按钮在弹窗里', async () => {
  const badge = await page.waitForSelector('pierce/.badge', { visible: true })
  assert.match(await badge.evaluate((e) => e.textContent), /^\d\d:\d\d$/)
  assert.equal((await sw.get('runtime'))['rule-b'].session.targetValue, 'focus-b.localhost')
  const popup = await newPage(browser, errors)
  await popup.goto(ext('popup.html'))
  await popup.waitForSelector('.item .goal-text')
  assert.match(await textOf(popup), /写完 e2e 测试脚本/)
  assert.match(await textOf(popup), /focus-b\.localhost/)
  assert.match(await textOf(popup), /已完成/)
  await popup.close()
  await page.bringToFront()
})

await step('到点询问:页面弹出“完成了吗?”', async () => {
  await sw.patchSession('rule-b', { nextCheckInAt: Date.now() + 2500 })
  await sw.alarmIn(2500)
  await page.waitForSelector('pierce/.dialog', { visible: true, timeout: 20000 })
  assert.match(await page.$eval('pierce/.dialog h2', (e) => e.textContent), /完成了吗/)
  await shot(page, '7-overlay-checkin')
})

await step('回答“还没”达到上限:提示建议离开', async () => {
  await shadowClick(page, '还没')
  const tip = await page.waitForSelector('pierce/.dialog .tip', { visible: true })
  assert.match(await tip.evaluate((e) => e.textContent), /连续 1 次/)
  assert.match(await page.$eval('pierce/.dialog h2', (e) => e.textContent), /先离开/)
  await shot(page, '8-overlay-leave')
  const s = (await sw.get('runtime'))['rule-b'].session
  assert.equal(s.checkIns.length, 1)
  assert.equal(s.checkInIntervalMin, 7) // 15 分钟减半
})

await step('选择“继续”后弹窗关闭,会话仍在', async () => {
  await shadowClick(page, '继续')
  await page.waitForSelector('pierce/.backdrop', { hidden: true })
  assert.ok((await sw.get('runtime'))['rule-b'].session)
})

await step('在弹窗里点“已完成”结束会话,页面回到守门页并提示完成', async () => {
  // 页面角标只有倒计时,没有按钮;提前结束目标走工具栏弹窗
  const popup = await newPage(browser, errors)
  await popup.goto(ext('popup.html'))
  await popup.waitForSelector('.item .goal-text')
  await popup.click('.item ::-p-text(已完成)')
  await popup.close()
  await page.bringToFront()
  await waitFor(() => page.url().startsWith(ext('gate.html')), { label: '回到守门页' })
  assert.match(page.url(), /ended=ended/)
  await page.waitForSelector('.banner')
  assert.match(await textOf(page), /上一个目标结束了/)
  const history = await sw.get('sessions')
  assert.equal(history.find((s) => s.ruleId === 'rule-b').status, 'ended')
})

console.log('\n设置页')
await step('统计页汇总了刚才的会话', async () => {
  await page.goto(ext('options.html'))
  await page.click('[role="tab"] ::-p-text(统计)')
  await page.waitForSelector('.metrics')
  const text = await textOf(page)
  assert.match(text, /进入次数/)
  assert.doesNotMatch(text, /完成率/)
  assert.match(text, /测试站 A/)
  assert.match(text, /写完 e2e 测试脚本/)
  // 带上域名:规则下面按网站拆分,最近的会话里也有“网站”一列
  assert.match(text, /focus-a\.localhost/)
  assert.match(text, /focus-b\.localhost/)
  const heads = await page.$$eval('th', (els) => els.map((e) => e.textContent))
  assert.ok(heads.includes('网站'), JSON.stringify(heads))
  await shot(page, '9-stats')
})

await step('停用规则立即生效:进行中的会话随之结束,没有待生效提示', async () => {
  await page.click('[role="tab"] ::-p-text(规则)')
  await page.waitForSelector('.rule-card')
  assert.ok((await sw.get('runtime'))[ruleA]?.session, '停用前规则 A 应该有进行中的会话')
  await page.click('.rule-card .switch input')
  await waitFor(async () => (await sw.get('rules')).find((r) => r.id === ruleA).enabled === false, { label: '停用' })
  assert.equal((await page.$$('.banner-warn')).length, 0, '不应该再有冷静期提示')
  assert.equal((await sw.get('runtime'))[ruleA], undefined)
  assert.equal('pendingChange' in (await sw.get('rules')).find((r) => r.id === ruleA), false)
  await waitFor(async () => /已停用/.test(await textOf(page)), { label: '列表显示已停用' })
  await shot(page, '10-rules-disabled')
})

await step('重新启用规则', async () => {
  await page.click('.rule-card .switch input')
  await waitFor(async () => (await sw.get('rules')).find((r) => r.id === ruleA).enabled === true, { label: '启用' })
})

console.log('\n加入已有规则')
await step('弹窗里当前网站未受控时,可以选择新建规则或加入已有规则', async () => {
  const popup = await newPage(browser, errors)
  // 弹窗在测试里是普通标签页,拿不到“当前网站”,这里把 tabs.query 换成固定返回 focus-d
  await popup.evaluateOnNewDocument((url) => {
    chrome.tabs.query = async () => [{ url }]
  }, site.url('focus-d', '/watch'))
  await popup.goto(ext('popup.html'))
  const select = 'select[aria-label="加入到"]'
  await popup.waitForSelector(select)
  const labels = await popup.$$eval(`${select} option`, (os) => os.map((o) => o.textContent))
  assert.equal(labels[0], '新建规则')
  assert.ok(labels.includes('测试站 A'), JSON.stringify(labels))
  assert.ok(labels.includes('目标站 B'), JSON.stringify(labels))
  await popup.select(select, ruleA)
  await shot(popup, '11-popup-join')

  // 点“加入守门”会新开设置页并打开所选规则的编辑器
  const opened = browser.waitForTarget((t) => t.url().includes('options.html') && t.url().includes('add=focus-d.localhost'))
  await popup.click('::-p-text(留意这个网站)')
  const target = await opened
  const options = await target.asPage()
  await options.waitForSelector('.modal')
  const modal = await textOf(options)
  assert.match(modal, /编辑规则/)
  assert.match(modal, /已把 focus-d\.localhost 加入这条规则/)
  await shot(options, '12-editor-join')
  await options.close()
  // 点击后弹窗会自己 window.close(),可能已经不在了
  await popup.close().catch(() => {})
  await page.bringToFront()
})

await step('设置页 #add=<域名>&rule=<规则ID>:网站已预先加进规则,保存后立即生效', async () => {
  const options = await newPage(browser, errors)
  // 加入没有进行中会话的规则 B(规则 A 有进行中的会话,它下面的网站都会被放行,看不出拦截效果)
  await options.goto(ext('options.html#add=focus-d.localhost&rule=rule-b'))
  await options.waitForSelector('.modal')
  const chips = await options.$$eval('.modal .target', (els) => els.map((e) => e.textContent.replace('×', '').trim()))
  assert.deepEqual(chips, ['focus-b.localhost', 'focus-d.localhost'])
  // 地址里的 hash 已清掉,刷新不会重复打开
  assert.equal(new URL(options.url()).hash, '')
  await options.click('.modal .btn-primary')
  await options.waitForSelector('.modal', { hidden: true })

  const rule = (await sw.get('rules')).find((r) => r.id === 'rule-b')
  assert.deepEqual(rule.targets.map((t) => t.value), ['focus-b.localhost', 'focus-d.localhost'])
  const dnr = await sw.dnr()
  assert.ok(dnr.some((r) => r.condition.requestDomains[0] === 'focus-d.localhost'), '新网站没有生成拦截规则')
  await options.close()

  // 新加入的网站按这条规则的方式守门
  await page.goto(site.url('focus-d', '/x'))
  assert.ok(page.url().startsWith(ext('gate.html')), page.url())
  await page.waitForSelector('textarea') // 规则 B 是计划目标模式
  assert.match(await textOf(page), /目标站 B/)
})

await step('规则已占用的网站再加入会提示,不会打开编辑器', async () => {
  const options = await newPage(browser, errors)
  await options.goto(ext(`options.html#add=focus-d.localhost&rule=${ruleA}`))
  await options.waitForSelector('.toast')
  assert.match(await textOf(options), /focus-d\.localhost 已经在规则「目标站 B」里了/)
  assert.equal((await options.$$('.modal')).length, 0)
  await options.close()
  await page.bringToFront()
})

console.log('\n中英双语')
await step('在设置页切换到 English,整个界面随之变成英文并记住选择', async () => {
  const options = await newPage(browser, errors)
  await options.goto(ext('options.html'))
  await options.click('[role="tab"] ::-p-text(设置)')
  await options.waitForSelector('select[aria-label="语言"]')
  await options.select('select[aria-label="语言"]', 'en')
  await options.waitForFunction(() => document.querySelector('[role="tab"]')?.textContent === 'Rules', { timeout: 10000 })
  assert.equal(await options.title(), 'Attention · Settings')
  assert.equal(await options.evaluate(() => document.documentElement.lang), 'en')
  assert.equal((await sw.get('uiLocale')), 'en')
  await shot(options, '13-settings-en')

  // 其他页面也是英文:守门页、拦截页
  await page.goto(site.url('focus-d', '/en'))
  assert.ok(page.url().startsWith(ext('gate.html')), page.url())
  await page.waitForSelector('textarea')
  const gate = await textOf(page)
  assert.match(gate, /Where should your attention go/)
  assert.match(gate, /Not now/)
  // 规则名是用户自己起的,不算界面文案
  assert.doesNotMatch(gate.replace('目标站 B', ''), /[一-龥]/)
  await shot(page, '14-gate-en')

  // 改回跟随浏览器(刷新后回到“规则”标签页,先切到设置)
  await options.click('[role="tab"] ::-p-text(Settings)')
  await options.waitForSelector('select[aria-label="Language"]')
  await options.select('select[aria-label="Language"]', 'auto')
  await options.waitForFunction(() => document.querySelector('[role="tab"]')?.textContent === '规则', { timeout: 10000 })
  await options.close()
  await page.bringToFront()
})

await step('导出数据为合法 JSON', async () => {
  const res = await page.evaluate(() => chrome.runtime.sendMessage({ type: 'data:export' }))
  const data = JSON.parse(res.json)
  assert.equal(data.version, 1)
  assert.equal(data.rules.length, 4)
})

await step('没有页面错误', async () => {
  assert.deepEqual(errors, [])
})

await browser.close()
site.close()
const ok = summary()
process.exit(ok ? 0 : 1)
