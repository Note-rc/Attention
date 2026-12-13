import { beforeEach, describe, expect, it } from 'vitest'
import { createDefaultRule } from '@/core/constants'
import type { GuardRule } from '@/core/types'
import { Engine } from '@/engine/engine'
import { handleMessage } from '@/engine/router'
import { MemoryKV } from '@/engine/storage'
import type { DnrRuleSpec, NotifySpec, Platform, TabInfo } from '@/engine/types'

const MIN = 60_000
const EXT = 'chrome-extension://test/'

class FakePlatform implements Platform {
  dnr: DnrRuleSpec[] = []
  dnrCalls = 0
  wake: number | null = null
  tabs: TabInfo[] = []
  navigations: Array<{ tabId: number; url: string }> = []
  injected: number[] = []
  sent: Array<{ tabId: number; message: unknown }> = []
  notifications: NotifySpec[] = []
  clearedNotifications: string[] = []
  focusedTabs: number[] = []
  screenLocked = false

  async setRedirectRules(rules: DnrRuleSpec[]) {
    this.dnr = rules
    this.dnrCalls++
  }
  async scheduleWake(at: number | null) {
    this.wake = at
  }
  async listTabs() {
    return this.tabs.map((t) => ({ ...t }))
  }
  async navigateTab(tabId: number, url: string) {
    this.navigations.push({ tabId, url })
    const tab = this.tabs.find((t) => t.id === tabId)
    if (tab) tab.url = url
  }
  async sendToTab(tabId: number, message: unknown) {
    this.sent.push({ tabId, message })
  }
  async injectOverlay(tabId: number) {
    this.injected.push(tabId)
  }
  async notify(spec: NotifySpec) {
    this.notifications.push(spec)
  }
  async clearNotify(id: string) {
    this.clearedNotifications.push(id)
  }
  async focusTab(tabId: number) {
    this.focusedTabs.push(tabId)
  }
  async isScreenLocked() {
    return this.screenLocked
  }
  extensionUrl(path: string) {
    return EXT + path
  }
}

interface Env {
  engine: Engine
  platform: FakePlatform
  kv: MemoryKV
  clock: { t: number }
  makeEngine: () => Engine
}

function setup(): Env {
  const platform = new FakePlatform()
  const kv = new MemoryKV()
  const clock = { t: 1_000_000_000_000 }
  let n = 0
  const makeEngine = () =>
    new Engine({
      store: kv,
      platform,
      now: () => clock.t,
      uuid: () => `id-${++n}`,
      tzOffsetMin: () => 480,
    })
  return { engine: makeEngine(), platform, kv, clock, makeEngine }
}

function ruleDraft(over: Partial<GuardRule> = {}): GuardRule {
  return {
    ...createDefaultRule('r1', 'dev', 0),
    name: '视频网站',
    targets: [{ kind: 'web', value: 'youtube.com', addedAt: 0 }],
    mode: 'ask',
    durationOptionsMin: [5, 15, 30],
    defaultDurationMin: 15,
    lockoutMin: 30,
    ...over,
  }
}

describe('engine', () => {
  let env: Env
  beforeEach(() => {
    env = setup()
  })

  const addRule = async (over: Partial<GuardRule> = {}) => {
    const res = await env.engine.saveRule(ruleDraft(over))
    expect(res.ok).toBe(true)
  }
  const ytTab = (id = 1, active = true) => {
    env.platform.tabs.push({ id, url: 'https://www.youtube.com/watch?v=abc&t=1', active, windowFocused: true })
  }

  describe('规则与拦截规则', () => {
    it('没有规则时没有拦截规则,也不唤醒', async () => {
      await env.engine.init()
      expect(env.platform.dnr).toEqual([])
      expect(env.platform.wake).toBeNull()
    })

    it('保存规则后生成重定向到守门页的拦截规则', async () => {
      await addRule()
      expect(env.platform.dnr).toHaveLength(1)
      const [r] = env.platform.dnr
      expect(r.action).toEqual({
        type: 'redirect',
        redirect: { regexSubstitution: `${EXT}gate.html?rule=r1&url=\\0` },
      })
      expect(r.condition.requestDomains).toEqual(['youtube.com'])
    })

    it('拦截规则没变化时不重复写入', async () => {
      await addRule()
      const calls = env.platform.dnrCalls
      await env.engine.tick()
      await env.engine.tick()
      expect(env.platform.dnrCalls).toBe(calls)
    })

    it('校验:名称、冲突、非法网址', async () => {
      await addRule()
      const empty = await env.engine.saveRule(ruleDraft({ id: 'r2', name: '  ' }))
      expect(empty).toMatchObject({ ok: false, error: 'name_empty' })

      const conflict = await env.engine.saveRule(ruleDraft({ id: 'r2', name: '另一个' }))
      expect(conflict).toMatchObject({ ok: false, error: 'target_conflict', detail: '视频网站' })

      const bad = await env.engine.saveRule(
        ruleDraft({ id: 'r3', targets: [{ kind: 'web', value: 'localhost', addedAt: 0 }] }),
      )
      expect(bad).toMatchObject({ ok: false, error: 'target_invalid' })

      const dup = await env.engine.saveRule(
        ruleDraft({
          id: 'r4',
          targets: [
            { kind: 'web', value: 'bilibili.com', addedAt: 0 },
            { kind: 'web', value: 'bilibili.com', addedAt: 0 },
          ],
        }),
      )
      expect(dup).toMatchObject({ ok: false, error: 'target_duplicate' })

      const options = await env.engine.saveRule(ruleDraft({ id: 'r5', durationOptionsMin: [] }))
      expect(options).toMatchObject({ ok: false, error: 'duration_options_invalid' })
    })

    it('档位会去重排序,默认时长落在档位内', async () => {
      const res = await env.engine.saveRule(
        ruleDraft({ durationOptionsMin: [30, 5, 5, 15], defaultDurationMin: 20 }),
      )
      expect(res.ok && res.rule.durationOptionsMin).toEqual([5, 15, 30])
      expect(res.ok && res.rule.defaultDurationMin).toBe(15)
    })
  })

  describe('时间控制', () => {
    it('开始会话后放行,到期后拦截并锁定', async () => {
      await addRule()
      ytTab()
      const gate = await env.engine.gateOpen('r1')
      expect(gate).toMatchObject({ decision: 'gate', info: { mode: 'ask', durationOptionsMin: [5, 15, 30] } })

      expect(await env.engine.startTime('r1', 15)).toMatchObject({ ok: true })
      expect(env.platform.dnr[0].action).toEqual({ type: 'allow' })
      expect(env.platform.wake).toBe(env.clock.t + 15 * MIN)

      env.clock.t += 15 * MIN
      await env.engine.tick()

      // 标签页被带到拦截页,地址里保留原始网址
      expect(env.platform.navigations).toHaveLength(1)
      expect(env.platform.navigations[0].url).toBe(
        `${EXT}blocked.html?rule=r1&url=https://www.youtube.com/watch?v=abc&t=1`,
      )
      expect(env.platform.dnr[0].action).toMatchObject({ type: 'redirect' })
      expect(String((env.platform.dnr[0].action as { redirect: { regexSubstitution: string } }).redirect.regexSubstitution)).toContain('blocked.html')
      expect(await env.engine.gateOpen('r1')).toMatchObject({ decision: 'block' })

      // 锁定期结束后恢复守门
      env.clock.t += 30 * MIN
      await env.engine.tick()
      expect(env.platform.dnr[0].action).toMatchObject({
        redirect: { regexSubstitution: expect.stringContaining('gate.html') },
      })
      expect(env.platform.wake).toBeNull()
    })

    it('非法时长被拒绝', async () => {
      await addRule()
      expect(await env.engine.startTime('r1', 7)).toMatchObject({ ok: false, error: 'invalid_duration' })
      expect(await env.engine.startTime('nope', 5)).toMatchObject({ ok: false, error: 'not_found' })
    })

    it('并发开始会话只会成功一次', async () => {
      await addRule()
      const results = await Promise.all([env.engine.startTime('r1', 5), env.engine.startTime('r1', 15)])
      expect(results.filter((r) => r.ok)).toHaveLength(1)
      expect(results.find((r) => !r.ok)).toMatchObject({ error: 'session_active' })
    })

    it('Service Worker 重启后从存储恢复,并重新写入拦截规则', async () => {
      await addRule()
      await env.engine.startTime('r1', 15)
      const restarted = env.makeEngine()
      env.platform.dnr = []
      env.platform.wake = null
      await restarted.init()
      expect(env.platform.dnr[0].action).toEqual({ type: 'allow' })
      expect(env.platform.wake).toBe(env.clock.t + 15 * MIN)
    })

    it('紧急解锁:锁定期内可以开 5 分钟,次数用完后被拒绝', async () => {
      await addRule()
      await env.engine.startTime('r1', 5)
      env.clock.t += 5 * MIN
      await env.engine.tick()
      expect(await env.engine.emergencyUnlock('r1')).toMatchObject({ ok: true })
      expect(env.platform.dnr[0].action).toEqual({ type: 'allow' })
      env.clock.t += 5 * MIN
      await env.engine.tick()
      expect(await env.engine.emergencyUnlock('r1')).toMatchObject({ ok: false, error: 'emergency_limit' })
      const info = await env.engine.blockedInfo('r1')
      expect(info?.emergencyLeft).toBe(0)
      expect(info?.last?.status).toBe('expired')
    })
  })

  describe('会话记录触发的网站', () => {
    const sessionOf = async () => (await env.engine.snapshot()).runtime.r1?.session

    it('时间控制:带上网址时记下域名', async () => {
      await addRule()
      await env.engine.startTime('r1', 15, 'https://www.youtube.com/watch?v=abc')
      expect(await sessionOf()).toMatchObject({ targetValue: 'youtube.com', targetLabel: 'youtube.com' })
    })

    it('计划目标:记下命中的网站', async () => {
      await addRule({ mode: 'goal' })
      await env.engine.startGoal('r1', '看完这个教程就走', 10, 'https://m.youtube.com/')
      expect(await sessionOf()).toMatchObject({ targetValue: 'youtube.com' })
    })

    it('规则里有路径范围时,记下最具体的那个', async () => {
      await addRule({
        targets: [
          { kind: 'web', value: 'youtube.com', addedAt: 0 },
          { kind: 'web', value: 'youtube.com', pathPrefix: '/shorts', label: 'youtube.com/shorts', addedAt: 0 },
        ],
      })
      await env.engine.startTime('r1', 15, 'https://www.youtube.com/shorts/abc')
      expect(await sessionOf()).toMatchObject({ targetValue: 'youtube.com', targetLabel: 'youtube.com/shorts' })
    })

    it('没带网址或网址不在规则里时不记录', async () => {
      await addRule()
      await env.engine.startTime('r1', 15)
      const s = await sessionOf()
      expect(s?.targetValue).toBeUndefined()
      expect(s?.targetLabel).toBeUndefined()
    })

    it('紧急解锁的会话也记下网站', async () => {
      await addRule()
      await env.engine.startTime('r1', 5, 'https://youtube.com/')
      env.clock.t += 5 * MIN
      await env.engine.tick()
      await env.engine.emergencyUnlock('r1', 'https://youtube.com/')
      expect(await sessionOf()).toMatchObject({ emergency: true, targetValue: 'youtube.com' })
    })

    it('记录会随会话进入历史', async () => {
      await addRule()
      await env.engine.startTime('r1', 5, 'https://youtube.com/')
      env.clock.t += 5 * MIN
      await env.engine.tick()
      const { sessions } = await env.engine.snapshot()
      expect(sessions[0]).toMatchObject({ status: 'expired', targetValue: 'youtube.com' })
    })
  })

  describe('计划目标', () => {
    beforeEach(async () => {
      await addRule({ mode: 'goal', maxNotDoneCount: 2 })
    })

    it('目标太短被拒绝', async () => {
      expect(await env.engine.startGoal('r1', '看', 10)).toMatchObject({ ok: false, error: 'goal_too_short' })
    })

    it('到点后询问:有可见标签页时注入浮层,不发通知', async () => {
      ytTab()
      await env.engine.startGoal('r1', '看完那个教程', 10)
      env.clock.t += 10 * MIN
      await env.engine.tick()
      expect(env.platform.injected).toContain(1)
      expect(env.platform.sent).toContainEqual({ tabId: 1, message: { type: 'state-changed' } })
      expect(env.platform.notifications).toHaveLength(0)
      const state = await env.engine.pageState('https://www.youtube.com/watch?v=abc')
      expect(state).toMatchObject({ mode: 'goal', phase: 'checkIn', goalText: '看完那个教程' })
    })

    it('没有可见的标签页时用通知兜底,回答和点击正文都会清理通知', async () => {
      ytTab(1, false)
      await env.engine.startGoal('r1', '看完那个教程', 10)
      env.clock.t += 10 * MIN
      await env.engine.tick()
      expect(env.platform.notifications).toHaveLength(1)
      expect(env.platform.notifications[0]).toMatchObject({ id: 'checkin:r1', buttons: ['完成了', '还没'] })

      await env.engine.openCheckInNotification('r1')
      expect(env.platform.clearedNotifications).toContain('checkin:r1')
      expect(env.platform.focusedTabs).toEqual([1])
      expect(env.platform.injected).toContain(1)

      env.platform.clearedNotifications = []
      await env.engine.answer('r1', 'notYet')
      expect(env.platform.clearedNotifications).toContain('checkin:r1')
    })

    it('关闭通知开关后不再发通知', async () => {
      const st = (await env.engine.snapshot()).settings
      await env.engine.saveSettings({ ...st, notificationsEnabled: false })
      ytTab(1, false)
      await env.engine.startGoal('r1', '看完那个教程', 10)
      env.clock.t += 10 * MIN
      await env.engine.tick()
      expect(env.platform.notifications).toHaveLength(0)
    })

    it('回答“完成了”后结束会话,标签页回到守门页并带上结果', async () => {
      ytTab()
      await env.engine.startGoal('r1', '看完那个教程', 10)
      env.clock.t += 10 * MIN
      await env.engine.tick()
      expect(await env.engine.answer('r1', 'done')).toMatchObject({ ok: true, suggestLeave: false })
      expect(env.platform.navigations.at(-1)?.url).toBe(
        `${EXT}gate.html?rule=r1&ended=ended&url=https://www.youtube.com/watch?v=abc&t=1`,
      )
      const snap = await env.engine.snapshot()
      expect(snap.sessions).toHaveLength(1)
      expect(snap.sessions[0]).toMatchObject({ status: 'ended', goalText: '看完那个教程' })
      expect(snap.runtime.r1).toBeUndefined()
    })

    it('连续“还没”达到上限后建议离开', async () => {
      await env.engine.startGoal('r1', '看完那个教程', 10)
      env.clock.t += 10 * MIN
      await env.engine.tick()
      expect(await env.engine.answer('r1', 'notYet')).toMatchObject({ ok: true, suggestLeave: false })
      env.clock.t += 10 * MIN
      await env.engine.tick()
      expect(await env.engine.answer('r1', 'notYet')).toMatchObject({ ok: true, suggestLeave: true })
    })

    it('没有询问时回答会被拒绝;可以不等询问主动结束', async () => {
      await env.engine.startGoal('r1', '看完那个教程', 10)
      expect(await env.engine.answer('r1', 'done')).toMatchObject({ ok: false, error: 'no_prompt' })
      expect(await env.engine.finish('r1', 'done')).toMatchObject({ ok: true })
      expect((await env.engine.snapshot()).sessions[0]).toMatchObject({ status: 'ended', checkIns: [] })
    })

    it('页面状态:不在会话中返回空', async () => {
      expect(await env.engine.pageState('https://www.youtube.com/')).toBeNull()
      expect(await env.engine.pageState('https://example.com/')).toBeNull()
    })
  })

  describe('兜底拦截(重定向规则漏掉的导航)', () => {
    const URL_YT = 'https://www.youtube.com/watch?v=abc&t=1'

    it('没有会话时把标签页送去守门页,保留原始网址', async () => {
      await addRule()
      ytTab(5)
      await env.engine.guardTab(5, URL_YT)
      expect(env.platform.navigations).toEqual([{ tabId: 5, url: `${EXT}gate.html?rule=r1&url=${URL_YT}` }])
    })

    it('有进行中的会话时放行', async () => {
      await addRule()
      ytTab(5)
      await env.engine.startTime('r1', 15)
      await env.engine.guardTab(5, URL_YT)
      expect(env.platform.navigations).toEqual([])
    })

    it('锁定期内送去拦截页', async () => {
      await addRule()
      ytTab(5)
      await env.engine.startTime('r1', 15)
      env.clock.t += 15 * MIN
      await env.engine.tick()
      // 到期时已有的标签页会被带去拦截页;模拟用户在锁定期里又打开了目标网站
      env.platform.navigations = []
      env.platform.tabs = []
      ytTab(6)
      await env.engine.guardTab(6, URL_YT)
      expect(env.platform.navigations).toEqual([{ tabId: 6, url: `${EXT}blocked.html?rule=r1&url=${URL_YT}` }])
    })

    it('没命中规则、扩展自己的页面、已停用的规则都不处理', async () => {
      await addRule()
      env.platform.tabs.push({ id: 7, url: 'https://example.com/', active: true, windowFocused: true })
      await env.engine.guardTab(7, 'https://example.com/')
      await env.engine.guardTab(8, `${EXT}gate.html?rule=r1&url=${URL_YT}`)
      await env.engine.saveRule(ruleDraft({ enabled: false }))
      ytTab(9)
      await env.engine.guardTab(9, URL_YT)
      expect(env.platform.navigations).toEqual([])
    })

    it('标签页在排队期间已经换了地址就不再导航', async () => {
      await addRule()
      env.platform.tabs.push({ id: 5, url: `${EXT}gate.html?rule=r1&url=${URL_YT}`, active: true, windowFocused: true })
      await env.engine.guardTab(5, URL_YT)
      expect(env.platform.navigations).toEqual([])
    })
  })

  describe('离开与返回', () => {
    it('关闭全部目标标签页超过宽限期后会话结束,期间回来则继续', async () => {
      await addRule({ graceLeaveSec: 60 })
      ytTab()
      await env.engine.startTime('r1', 30)

      env.platform.tabs = []
      await env.engine.tabsChanged()
      expect((await env.engine.snapshot()).runtime.r1.session?.leftAt).toBeDefined()

      env.clock.t += 30_000
      ytTab()
      await env.engine.tabsChanged()
      expect((await env.engine.snapshot()).runtime.r1.session?.leftAt).toBeUndefined()

      env.platform.tabs = []
      await env.engine.tabsChanged()
      env.clock.t += 61_000
      await env.engine.tick()
      const snap = await env.engine.snapshot()
      expect(snap.runtime.r1).toBeUndefined()
      expect(snap.sessions[0].status).toBe('ended')
      expect(env.platform.dnr[0].action).toMatchObject({ type: 'redirect' })
    })

    it('开始会话后标签页还停留在守门页时不算离开', async () => {
      await addRule()
      env.platform.tabs.push({
        id: 9,
        url: `${EXT}gate.html?rule=r1&url=https://www.youtube.com/`,
        active: true,
        windowFocused: true,
      })
      await env.engine.startTime('r1', 15)
      await env.engine.tabsChanged()
      expect((await env.engine.snapshot()).runtime.r1.session?.leftAt).toBeUndefined()
    })

    it('命中会话的标签页会被注入浮层', async () => {
      await addRule()
      ytTab(3)
      await env.engine.startTime('r1', 15)
      await env.engine.tabsChanged()
      expect(env.platform.injected).toEqual([3])
    })

    describe('只有显示在眼前或正在发声的标签页才算在使用', () => {
      const session = async () => (await env.engine.snapshot()).runtime.r1.session

      it('目标标签页挂在后台算离开,时间暂停;切回来后顺延', async () => {
        await addRule()
        ytTab(1, false)
        await env.engine.startTime('r1', 15)
        const deadline = (await session())?.deadlineAt as number

        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBe(env.clock.t)
        expect(await env.engine.pageState('https://www.youtube.com/watch?v=abc')).toMatchObject({ leftAt: env.clock.t })

        // 在后台挂了 5 分钟(在默认的 10 分钟宽限期内),会话没有到期,也没有消耗时间
        env.clock.t += 5 * MIN
        await env.engine.tick()
        expect(await session()).toMatchObject({ status: 'active', deadlineAt: deadline })

        env.platform.tabs[0].active = true
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeUndefined()
        expect((await session())?.deadlineAt).toBe(deadline + 5 * MIN)
      })

      it('离开与返回时通知该规则的标签页刷新浮层,避免角标停留在旧状态', async () => {
        await addRule()
        ytTab(1)
        await env.engine.startTime('r1', 15)
        env.platform.sent = []

        // 没有状态变化时不发消息
        await env.engine.tabsChanged()
        expect(env.platform.sent).toEqual([])

        env.platform.tabs[0].active = false
        await env.engine.tabsChanged()
        expect(env.platform.sent).toEqual([{ tabId: 1, message: { type: 'state-changed' } }])

        // 仍在离开状态,再次触发不重复通知
        env.platform.sent = []
        await env.engine.tabsChanged()
        expect(env.platform.sent).toEqual([])

        env.platform.tabs[0].active = true
        await env.engine.tabsChanged()
        expect(env.platform.sent).toEqual([{ tabId: 1, message: { type: 'state-changed' } }])
      })

      it('同一窗口里切到别的标签页算离开,切回来算返回', async () => {
        await addRule()
        ytTab(1)
        env.platform.tabs.push({ id: 2, url: 'https://example.com/', active: false, windowFocused: true })
        await env.engine.startTime('r1', 15)
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeUndefined()

        env.platform.tabs[0].active = false
        env.platform.tabs[1].active = true
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeDefined()

        env.platform.tabs[0].active = true
        env.platform.tabs[1].active = false
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeUndefined()
      })

      it('窗口失去焦点算离开,超过宽限期会话结束', async () => {
        await addRule({ graceLeaveSec: 60 })
        ytTab(1)
        await env.engine.startTime('r1', 15)

        env.platform.tabs[0].windowFocused = false
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeDefined()

        env.clock.t += 61_000
        await env.engine.tick()
        const snap = await env.engine.snapshot()
        expect(snap.runtime.r1).toBeUndefined()
        expect(snap.sessions[0].status).toBe('ended')
      })

      it('拿不到窗口焦点信息时,当前标签页仍算在使用', async () => {
        await addRule()
        env.platform.tabs.push({ id: 1, url: 'https://www.youtube.com/', active: true })
        await env.engine.startTime('r1', 15)
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeUndefined()
      })

      it('后台标签页正在发声(听音乐、看视频)仍算在使用', async () => {
        await addRule()
        ytTab(1, false)
        env.platform.tabs[0].audible = true
        await env.engine.startTime('r1', 15)
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeUndefined()

        env.platform.tabs[0].audible = false
        await env.engine.tabsChanged()
        expect((await session())?.leftAt).toBeDefined()
      })

      it('只在后台开着别的规则的标签页,不会让这条规则继续计时', async () => {
        await addRule()
        await env.engine.saveRule(
          ruleDraft({ id: 'r2', name: 'B 站', targets: [{ kind: 'web', value: 'bilibili.com', addedAt: 0 }] }),
        )
        ytTab(1, false)
        env.platform.tabs.push({ id: 2, url: 'https://www.bilibili.com/', active: true, windowFocused: true })
        await env.engine.startTime('r1', 15)
        await env.engine.startTime('r2', 15)
        await env.engine.tabsChanged()

        const snap = await env.engine.snapshot()
        expect(snap.runtime.r1.session?.leftAt).toBeDefined()
        expect(snap.runtime.r2.session?.leftAt).toBeUndefined()
      })

      it('后台标签页不注入浮层,显示在眼前的才注入', async () => {
        await addRule()
        ytTab(3, false)
        ytTab(4, true)
        await env.engine.startTime('r1', 15)
        await env.engine.tabsChanged()
        expect(env.platform.injected).toEqual([4])
      })
    })
  })

  describe('范围重叠的规则(youtube.com 与 youtube.com/shorts)', () => {
    const shorts = (over: Partial<GuardRule> = {}) =>
      env.engine.saveRule(
        ruleDraft({
          id: 'r2',
          name: '短视频',
          targets: [{ kind: 'web', value: 'youtube.com', pathPrefix: '/shorts', addedAt: 0 }],
          ...over,
        }),
      )
    /** 取出范围大(youtube.com)和范围小(youtube.com/shorts)两条拦截规则 */
    const pair = () => {
      const wide = env.platform.dnr.find((r) => r.condition.regexFilter === '^https?://.*')
      const narrow = env.platform.dnr.find((r) => r.condition.regexFilter.includes('/shorts'))
      expect(wide).toBeDefined()
      expect(narrow).toBeDefined()
      return { wide: wide!, narrow: narrow! }
    }
    const target = (r: DnrRuleSpec) => (r.action.type === 'redirect' ? r.action.redirect.regexSubstitution : 'allow')

    it('范围大的规则有会话时,范围小的规则照样守门', async () => {
      await addRule()
      await shorts()
      await env.engine.startTime('r1', 15)

      const { wide, narrow } = pair()
      expect(wide.action.type).toBe('allow')
      expect(target(narrow)).toContain('gate.html?rule=r2')
      expect(narrow.priority).toBeGreaterThan(wide.priority)
    })

    it('范围大的规则有会话时,范围小的规则被锁定也照样拦截', async () => {
      await addRule()
      await shorts()
      await env.engine.startTime('r2', 5)
      env.clock.t += 5 * MIN
      await env.engine.tick()
      await env.engine.startTime('r1', 15)

      const { wide, narrow } = pair()
      expect(wide.action.type).toBe('allow')
      expect(target(narrow)).toContain('blocked.html?rule=r2')
      expect(narrow.priority).toBeGreaterThan(wide.priority)
    })

    it('范围小的规则有会话时放行,范围大的规则守门不影响它', async () => {
      await addRule()
      await shorts()
      await env.engine.startTime('r2', 15)

      const { wide, narrow } = pair()
      expect(narrow.action.type).toBe('allow')
      expect(target(wide)).toContain('gate.html?rule=r1')
      expect(narrow.priority).toBeGreaterThan(wide.priority)
    })
  })

  describe('规则修改', () => {
    it('放宽和收紧都立即生效', async () => {
      await addRule()
      const loosen = await env.engine.saveRule(ruleDraft({ lockoutMin: 0 }))
      expect(loosen).toMatchObject({ ok: true })
      expect((await env.engine.snapshot()).rules[0].lockoutMin).toBe(0)
      expect(env.platform.wake).toBeNull()

      await env.engine.saveRule(ruleDraft({ lockoutMin: 60 }))
      expect((await env.engine.snapshot()).rules[0].lockoutMin).toBe(60)
    })

    it('没有实际变化时不刷新更新时间', async () => {
      await addRule()
      const before = (await env.engine.snapshot()).rules[0]
      env.clock.t += MIN
      await env.engine.saveRule(ruleDraft())
      expect((await env.engine.snapshot()).rules[0].updatedAt).toBe(before.updatedAt)
    })

    it('停用规则:立即结束进行中的会话并撤销拦截', async () => {
      await addRule()
      await env.engine.startTime('r1', 30)
      await env.engine.saveRule(ruleDraft({ enabled: false }))
      const snap = await env.engine.snapshot()
      expect(snap.runtime.r1).toBeUndefined()
      expect(snap.sessions).toHaveLength(1)
      expect(env.platform.dnr).toEqual([])
    })

    it('删除规则:立即结束进行中的会话', async () => {
      await addRule()
      await env.engine.startTime('r1', 30)
      await env.engine.saveRule(ruleDraft({ deleted: true }))
      const snap = await env.engine.snapshot()
      expect(snap.runtime.r1).toBeUndefined()
      expect(env.platform.dnr).toEqual([])
    })

    it('设置只有通知开关,且立即生效', async () => {
      const st = (await env.engine.snapshot()).settings
      expect('cooldownMin' in st).toBe(false)
      const res = await env.engine.saveSettings({ ...st, notificationsEnabled: !st.notificationsEnabled })
      expect(res.ok && res.settings.notificationsEnabled).toBe(!st.notificationsEnabled)
    })

    it('旧版本的已完成和已放弃会话在读取时都按自己结束处理', async () => {
      await addRule()
      const old = (id: string, status: string) => ({
        id,
        ruleId: 'r1',
        mode: 'goal',
        startedAt: 1,
        endedAt: 2,
        checkIns: [],
        status,
        deviceId: 'dev',
        schemaVersion: 1,
        updatedAt: 3,
        deleted: false,
      })
      env.kv.data.sessions = [old('s1', 'completed'), old('s2', 'abandoned'), old('s3', 'expired')]
      const snap = await env.makeEngine().snapshot()
      expect(snap.sessions.map((s) => s.status)).toEqual(['ended', 'ended', 'expired'])
    })

    it('旧版本留下的冷静期数据在读取时被丢弃', async () => {
      await addRule()
      const rules = env.kv.data.rules as Array<Record<string, unknown>>
      const settings = env.kv.data.settings as Record<string, unknown>
      rules[0].pendingChange = { patch: { lockoutMin: 0 }, effectiveAt: env.clock.t + MIN }
      settings.cooldownMin = 10
      settings.pendingCooldown = { value: 0, effectiveAt: env.clock.t + MIN }

      const snap = await env.makeEngine().snapshot()
      expect(snap.rules[0].lockoutMin).toBe(30)
      expect('pendingChange' in snap.rules[0]).toBe(false)
      expect('cooldownMin' in snap.settings).toBe(false)
      expect('pendingCooldown' in snap.settings).toBe(false)
    })
  })

  describe('今日统计', () => {
    it('守门页展示今天的次数和用时', async () => {
      await addRule()
      await env.engine.startTime('r1', 5)
      env.clock.t += 5 * MIN
      await env.engine.tick()
      env.clock.t += 30 * MIN
      await env.engine.tick()
      const g = await env.engine.gateOpen('r1')
      expect(g).toMatchObject({ decision: 'gate', info: { todayCount: 1, todayMinutes: 5 } })
    })

    it('守门页同时给出全部规则合计的今日投入,含别的规则进行中的会话', async () => {
      await addRule()
      await addRule({ id: 'r2', name: '另一个', targets: [{ kind: 'web', value: 'bilibili.com', addedAt: 0 }] })
      await env.engine.startTime('r1', 5)
      env.clock.t += 5 * MIN
      await env.engine.tick()
      env.clock.t += 30 * MIN
      await env.engine.tick()
      await env.engine.startTime('r2', 5)
      env.clock.t += 3 * MIN
      const g = await env.engine.gateOpen('r1')
      expect(g).toMatchObject({
        decision: 'gate',
        info: { todayCount: 1, todayMinutes: 5, todayTotalCount: 2, todayTotalMinutes: 8 },
      })
    })
  })

  describe('导入导出', () => {
    it('导出后在另一台设备导入得到相同的规则', async () => {
      await addRule()
      await env.engine.startTime('r1', 5)
      const { json } = await env.engine.exportData()

      const other = setup()
      const res = await other.engine.importData(json)
      expect(res).toMatchObject({ ok: true, rules: 1 })
      const snap = await other.engine.snapshot()
      expect(snap.rules.map((r) => r.id)).toEqual(['r1'])
      expect(snap.runtime).toEqual({})
      expect(other.platform.dnr).toHaveLength(1)
    })

    it('导出时过滤仅本设备的 ios 与 harmony 目标,且不影响本地状态', async () => {
      await addRule({
        targets: [
          { kind: 'web', value: 'youtube.com', addedAt: 0 },
          { kind: 'android', value: 'com.example.video', addedAt: 0 },
          { kind: 'ios', value: 'opaque-ios-token', addedAt: 0 },
          { kind: 'harmony', value: 'opaque-harmony-token', addedAt: 0 },
        ],
      })
      const { json } = await env.engine.exportData()
      const exported = JSON.parse(json) as { rules: GuardRule[] }
      expect(exported.rules[0].targets.map((t) => t.kind)).toEqual(['web', 'android'])
      expect((await env.engine.snapshot()).rules[0].targets.map((t) => t.kind)).toEqual([
        'web',
        'android',
        'ios',
        'harmony',
      ])
    })

    it('非法数据被拒绝且不改变状态', async () => {
      await addRule()
      expect(await env.engine.importData('不是 json')).toMatchObject({ ok: false, error: 'invalid_json' })
      expect(await env.engine.importData('{"version":2}')).toMatchObject({ ok: false, error: 'invalid_json' })
      expect(await env.engine.importData('{"version":1,"rules":[{"id":1}]}')).toMatchObject({ ok: false })
      const { json } = await env.engine.exportData()
      const badMode = JSON.parse(json)
      badMode.rules[0].mode = 'invalid'
      expect(await env.engine.importData(JSON.stringify(badMode))).toMatchObject({ ok: false, error: 'invalid_json' })
      const badLockout = JSON.parse(json)
      badLockout.rules[0].lockoutMin = -5
      expect(await env.engine.importData(JSON.stringify(badLockout))).toMatchObject({ ok: false, error: 'invalid_json' })
      expect((await env.engine.snapshot()).rules).toHaveLength(1)
    })

    it('跨设备同目标不同 id 的规则允许合并,不因 target_conflict 拒收', async () => {
      await addRule()
      const { json } = await env.engine.exportData()
      const data = JSON.parse(json)
      data.rules[0].id = 'r-other-device'
      data.rules[0].deviceId = 'other-dev'
      expect(await env.engine.importData(JSON.stringify(data))).toMatchObject({ ok: true, rules: 1 })
      expect((await env.engine.snapshot()).rules.map((r) => r.id)).toEqual(['r1', 'r-other-device'])
    })

    it('导入时更新的一方整条记录覆盖,放宽的改动立即生效', async () => {
      await addRule()
      const { json } = await env.engine.exportData()
      const data = JSON.parse(json)
      data.rules[0].lockoutMin = 0
      data.rules[0].updatedAt += 1000
      data.rules[0].deviceId = 'zzz'
      await env.engine.importData(JSON.stringify(data))
      const snap = await env.engine.snapshot()
      expect(snap.rules[0].lockoutMin).toBe(0)
    })

    it('旧版本导出的会话状态在导入时转换为自己结束', async () => {
      const t = env.clock.t
      const old = (id: string, status: string) => ({
        id,
        ruleId: 'r1',
        mode: 'goal',
        startedAt: t - 2,
        endedAt: t - 1,
        checkIns: [],
        status,
        deviceId: 'chrome-1',
        schemaVersion: 1,
        updatedAt: t,
        deleted: false,
      })
      const data = { version: 1, rules: [], sessions: [old('s1', 'completed'), old('s2', 'abandoned')] }
      expect(await env.engine.importData(JSON.stringify(data))).toMatchObject({ ok: true, sessions: 2 })
      const snap = await env.engine.snapshot()
      expect(snap.sessions.map((s) => s.status)).toEqual(['ended', 'ended'])
    })

    it('旧版本导出的冷静期字段在导入时被丢弃', async () => {
      await addRule()
      const { json } = await env.engine.exportData()
      const data = JSON.parse(json)
      data.rules[0].lockoutMin = 5
      data.rules[0].updatedAt += 1000
      data.rules[0].deviceId = 'zzz'
      data.rules[0].pendingChange = { patch: { lockoutMin: 0 }, effectiveAt: 1 }
      data.settings.cooldownMin = 10
      data.settings.pendingCooldown = { value: 0, effectiveAt: 1 }
      data.settings.updatedAt += 1000
      data.settings.deviceId = 'zzz'
      await env.engine.importData(JSON.stringify(data))
      const snap = await env.engine.snapshot()
      expect(snap.rules[0].lockoutMin).toBe(5)
      expect('pendingChange' in snap.rules[0]).toBe(false)
      expect('cooldownMin' in snap.settings).toBe(false)
      expect('pendingCooldown' in snap.settings).toBe(false)
    })
  })

  describe('锁屏与唤醒', () => {
    const URL_YT = 'https://www.youtube.com/watch?v=abc&t=1'

    it('锁屏期间暂停计时(即使窗口仍有焦点),宽限期内唤醒后顺延继续', async () => {
      await addRule({ graceLeaveSec: 1800 })
      ytTab(1)
      expect(await env.engine.startTime('r1', 15)).toMatchObject({ ok: true })
      const deadline = (await env.engine.snapshot()).runtime.r1.session?.deadlineAt as number

      env.platform.screenLocked = true
      await env.engine.tabsChanged()
      expect((await env.engine.snapshot()).runtime.r1.session?.leftAt).toBe(env.clock.t)

      env.clock.t += 20 * MIN
      await env.engine.tick()
      expect(env.platform.navigations).toEqual([])
      expect((await env.engine.snapshot()).runtime.r1.session?.status).toBe('active')

      env.platform.screenLocked = false
      await env.engine.tabsChanged()
      const session = (await env.engine.snapshot()).runtime.r1.session
      expect(session?.leftAt).toBeUndefined()
      expect(session?.deadlineAt).toBe(deadline + 20 * MIN)
      expect(env.platform.navigations).toEqual([])
    })

    it('锁屏超过宽限期会话结束,已打开的受控标签页被带回守门页', async () => {
      await addRule({ graceLeaveSec: 60 })
      ytTab(1)
      await env.engine.startTime('r1', 15)

      env.platform.screenLocked = true
      await env.engine.tabsChanged()
      env.clock.t += 61_000
      await env.engine.tick()

      expect((await env.engine.snapshot()).runtime.r1).toBeUndefined()
      expect(env.platform.navigations).toEqual([{ tabId: 1, url: `${EXT}gate.html?rule=r1&url=${URL_YT}` }])
    })

    it('唤醒时仍停留在无会话或已锁定的受控标签页,会被立即拦截且不重复跳转', async () => {
      await addRule({ graceLeaveSec: 60 })
      ytTab(1)
      await env.engine.startTime('r1', 15)

      // 锁屏后直接睡眠,未触发 tick 就唤醒
      env.platform.screenLocked = true
      await env.engine.tabsChanged()
      env.clock.t += 61_000
      env.platform.screenLocked = false
      await env.engine.tabsChanged()

      expect(env.platform.navigations).toEqual([{ tabId: 1, url: `${EXT}gate.html?rule=r1&url=${URL_YT}` }])

      // 锁定期内唤醒时停留在受控标签页应跳去拦截页
      env.platform.navigations = []
      env.platform.tabs = [{ id: 2, url: URL_YT, active: true, windowFocused: true }]
      await env.engine.startTime('r1', 5)
      env.clock.t += 5 * MIN
      await env.engine.tick()
      env.platform.navigations = []
      env.platform.tabs = [{ id: 2, url: URL_YT, active: true, windowFocused: true }]
      await env.engine.tabsChanged()
      expect(env.platform.navigations).toEqual([{ tabId: 2, url: `${EXT}blocked.html?rule=r1&url=${URL_YT}` }])
    })

    it('Service Worker 唤醒重启 init() 时,拦截当前仍停留在受控页面的标签页', async () => {
      await addRule()
      ytTab(1)
      const restarted = env.makeEngine()
      await restarted.init()
      expect(env.platform.navigations).toEqual([{ tabId: 1, url: `${EXT}gate.html?rule=r1&url=${URL_YT}` }])
    })

    it('内容脚本查询 page:getState 时若会话已失效,顺带将该标签页送回守门页', async () => {
      await addRule()
      ytTab(5)
      const res = await handleMessage(env.engine, { type: 'page:getState', url: URL_YT }, 5)
      expect(res).toBeNull()
      expect(env.platform.navigations).toEqual([{ tabId: 5, url: `${EXT}gate.html?rule=r1&url=${URL_YT}` }])
    })
  })

  describe('消息路由', () => {
    it('按类型分发给引擎', async () => {
      await addRule()
      expect(await handleMessage(env.engine, { type: 'gate:open', ruleId: 'r1' })).toMatchObject({
        decision: 'gate',
      })
      expect(
        await handleMessage(env.engine, { type: 'session:startTime', ruleId: 'r1', durationMin: 5 }),
      ).toMatchObject({ ok: true })
      expect(await handleMessage(env.engine, { type: 'page:tick' })).toEqual({ ok: true })
      expect(
        await handleMessage(env.engine, { type: 'page:getState', url: 'https://youtube.com/' }),
      ).toMatchObject({ mode: 'time', phase: 'timeSession' })
    })
  })
})
