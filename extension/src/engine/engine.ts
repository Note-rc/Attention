import { DAY_MS, EMERGENCY_LIMIT_PER_DAY, GOAL_MIN_LENGTH } from '@/core/constants'
import { allowedCheckInOptions, localDayKey, nextWakeAt, phaseOf, step, usedMs } from '@/core/fsm'
import { deepEqual } from '@/core/deepEqual'
import { mergeRules, mergeSessions, mergeSettings } from '@/core/merge'
import type {
  CheckInAnswer,
  FsmEffect,
  FsmEvent,
  FsmResult,
  GuardRule,
  Session,
  SessionTarget,
  Settings,
} from '@/core/types'
import { isActiveRule, matchRuleTarget, resolveRuleForUrl } from '@/core/webTarget'
import { localeReady, t } from '@/i18n'
import { buildDnrRules } from './dnr'
import type {
  BlockedInfo,
  GateInfo,
  GateOpenResult,
  OpFailure,
  PageState,
} from './messages'
import { buildPageUrl, parsePageParams, type PageName } from './pageUrl'
import { dropLegacyRule, dropLegacySettings, loadState, migrateSession, saveState } from './storage'
import type { AppState, EngineDeps, TabInfo } from './types'
import { isValidImportPayload, validateRuleDraft } from './validate'

/** 历史会话保留天数与条数上限 */
const HISTORY_DAYS = 90
const HISTORY_MAX = 3000
const MIN_WAKE_DELAY_MS = 1000

interface Work {
  state: AppState
  now: number
  dirty: boolean
  /** 状态落盘并同步拦截规则之后再执行的副作用(导航标签页、发通知等) */
  after: Array<() => Promise<void>>
}

type Failure = OpFailure
const ok = { ok: true } as const

/** 这次打开的网址命中规则里的哪个目标,没有网址或没命中时返回空对象(会话里就不记录目标) */
function sessionTargetOf(rule: GuardRule, url: string | undefined): SessionTarget {
  const target = url ? matchRuleTarget(rule, url) : null
  return target ? { targetValue: target.value, targetLabel: target.label ?? target.value } : {}
}

/** 标签页正显示在用户眼前:是所在窗口的当前标签页,并且该窗口有焦点(拿不到窗口焦点时按有焦点算) */
function isTabVisible(tab: TabInfo): boolean {
  return tab.active && tab.windowFocused !== false
}

/**
 * 标签页算不算“在使用”(用来判定离开 / 返回):正显示在眼前,或者正在发声(后台听音乐、看视频)。
 * 挂在后台、没有声音的标签页不算,与 Android 的“前台才算使用”对齐。
 */
function isTabInUse(tab: TabInfo): boolean {
  return isTabVisible(tab) || tab.audible === true
}

/**
 * 引擎:把纯函数的状态机接到存储和浏览器上。
 * 所有操作串行执行(每次都是 读取 -> 修改 -> 落盘 -> 同步拦截规则与唤醒 -> 副作用),
 * 因此 Service Worker 被回收重启后只要重新创建引擎即可,不依赖任何内存状态。
 */
export class Engine {
  private queue: Promise<unknown> = Promise.resolve()
  private lastDnr: string | null = null
  private lastWake: number | null | undefined = undefined

  constructor(private deps: EngineDeps) {}

  // ---------------------------------------------------------------- 读取

  /** 当前完整状态的副本 */
  snapshot(): Promise<AppState> {
    return this.run((w) => structuredClone(w.state))
  }

  /** 启动或唤醒时调用:结算到期事件,对账拦截规则与唤醒,并拦截当前停留在受控页面且不再放行的标签页 */
  init(): Promise<void> {
    return this.run(async (w) => {
      const locked = (await this.deps.platform.isScreenLocked?.()) === true
      if (!locked) this.guardOpenTabs(w, await this.deps.platform.listTabs())
    })
  }

  /** 定时唤醒:run 的前置结算已经处理了所有到期事件 */
  tick(): Promise<void> {
    return this.run(() => undefined)
  }

  /** 守门页打开时调用:对规则执行一次 open 事件并告知该怎么处理 */
  gateOpen(ruleId: string): Promise<GateOpenResult> {
    return this.run((w) => {
      const rule = this.activeRule(w, ruleId)
      if (!rule) return { decision: 'none' }
      const res = this.stepRule(w, rule, { type: 'open', at: w.now })
      const last = res.effects[res.effects.length - 1]
      if (last?.type === 'block') return { decision: 'block', lockedUntil: res.runtime.lockedUntil ?? w.now }
      if (last?.type === 'allow') return { decision: 'allow' }
      return { decision: 'gate', info: this.gateInfo(w, rule) }
    })
  }

  /** 拦截页需要的信息 */
  blockedInfo(ruleId: string): Promise<BlockedInfo | null> {
    return this.run((w) => {
      const rule = w.state.rules.find((r) => r.id === ruleId && !r.deleted)
      if (!rule) return null
      const rt = w.state.runtime[ruleId]
      const lockedUntil = rt?.lockedUntil !== undefined && rt.lockedUntil > w.now ? rt.lockedUntil : undefined
      const today = localDayKey(w.now, this.deps.tzOffsetMin())
      const used = rt?.emergencyDay === today ? (rt.emergencyUsed ?? 0) : 0
      const last = [...w.state.sessions]
        .filter((s) => s.ruleId === ruleId)
        .sort((a, b) => (b.endedAt ?? b.startedAt) - (a.endedAt ?? a.startedAt))[0]
      return {
        ruleName: rule.name,
        lockedUntil,
        strictness: rule.strictness,
        emergencyLeft: Math.max(0, EMERGENCY_LIMIT_PER_DAY[rule.strictness] - used),
        last: last
          ? {
              mode: last.mode,
              goalText: last.goalText,
              status: last.status,
              startedAt: last.startedAt,
              endedAt: last.endedAt,
            }
          : undefined,
      }
    })
  }

  /** 内容脚本询问:这个地址当前是否处于会话中,以及浮层该显示什么;若会话已失效且知道标签页 ID,顺带兜底拦截 */
  pageState(url: string, tabId?: number): Promise<PageState | null> {
    return this.run((w) => {
      const rule = resolveRuleForUrl(w.state.rules, url)
      const rt = rule ? w.state.runtime[rule.id] : undefined
      const locked = rt?.lockedUntil !== undefined && rt.lockedUntil > w.now
      const s = rt?.session
      if (!rule || locked || !s || s.status !== 'active') {
        if (rule && tabId !== undefined) {
          this.queueGuardTab(w, tabId, url, rule.id, locked ? 'blocked' : 'gate')
        }
        return null
      }
      let streak = 0
      for (let i = s.checkIns.length - 1; i >= 0 && s.checkIns[i].answer === 'notYet'; i--) streak++
      return {
        ruleId: rule.id,
        ruleName: rule.name,
        mode: s.mode,
        phase: phaseOf(rt, w.now),
        now: w.now,
        deadlineAt: s.deadlineAt,
        goalText: s.goalText,
        nextCheckInAt: s.nextCheckInAt,
        awaitingAnswerSince: s.awaitingAnswerSince,
        leftAt: s.leftAt,
        intervalMin: s.checkInIntervalMin,
        notYetStreak: streak,
        maxNotDoneCount: rule.maxNotDoneCount,
      }
    })
  }

  // ---------------------------------------------------------------- 会话命令

  /** url: 这次要打开的网址,用来记录是哪个网站触发了会话(统计里展示),可为空 */
  startTime(ruleId: string, durationMin: number, url?: string): Promise<{ ok: true } | Failure> {
    return this.command(ruleId, (w, rule) =>
      this.stepRule(w, rule, {
        type: 'startTime',
        at: w.now,
        sessionId: this.deps.uuid(),
        durationMin,
        ...sessionTargetOf(rule, url),
      }),
    )
  }

  startGoal(ruleId: string, goalText: string, intervalMin: number, url?: string): Promise<{ ok: true } | Failure> {
    return this.command(ruleId, (w, rule) =>
      this.stepRule(w, rule, {
        type: 'startGoal',
        at: w.now,
        sessionId: this.deps.uuid(),
        goalText,
        intervalMin,
        ...sessionTargetOf(rule, url),
      }),
    )
  }

  answer(ruleId: string, answer: CheckInAnswer): Promise<{ ok: true; suggestLeave: boolean } | Failure> {
    return this.command(ruleId, (w, rule) => this.stepRule(w, rule, { type: 'answer', at: w.now, answer }))
  }

  finish(ruleId: string, answer: 'done' | 'giveUp'): Promise<{ ok: true } | Failure> {
    return this.command(ruleId, (w, rule) => this.stepRule(w, rule, { type: 'finish', at: w.now, answer }))
  }

  emergencyUnlock(ruleId: string, url?: string): Promise<{ ok: true } | Failure> {
    return this.command(ruleId, (w, rule) =>
      this.stepRule(w, rule, {
        type: 'emergencyUnlock',
        at: w.now,
        sessionId: this.deps.uuid(),
        ...sessionTargetOf(rule, url),
      }),
    )
  }

  /**
   * 标签页、窗口焦点、发声或锁屏状态变化:同步“离开 / 返回”事件,给命中会话且正显示的标签页注入浮层,
   * 并拦截当前仍停留在受控页面但已无有效会话(或已锁定)的标签页。
   * 只有未锁屏且“在使用”的标签页(见 isTabInUse)才算该规则在场;锁屏或后台标签页不会让时间继续流逝。
   */
  tabsChanged(): Promise<void> {
    return this.run(async (w) => {
      const [tabs, screenLocked] = await Promise.all([
        this.deps.platform.listTabs(),
        this.deps.platform.isScreenLocked?.() ?? Promise.resolve(false),
      ])
      // 离开 / 返回会冻结或顺延倒计时,浮层要立刻重读状态,否则角标会停在旧值直到下一次定时同步
      const transitioned: GuardRule[] = []
      for (const rule of w.state.rules) {
        const rt = w.state.runtime[rule.id]
        const s = rt?.session
        if (!isActiveRule(rule) || !s || s.status !== 'active') continue
        const present = !screenLocked && tabs.some((t) => isTabInUse(t) && this.tabBelongsTo(w, t, rule))
        if (!present && s.leftAt === undefined) {
          this.stepRule(w, rule, { type: 'leave', at: w.now })
          transitioned.push(rule)
        } else if (present && s.leftAt !== undefined) {
          this.stepRule(w, rule, { type: 'return', at: w.now })
          transitioned.push(rule)
        }
      }
      if (!screenLocked) this.guardOpenTabs(w, tabs)
      const inject = screenLocked
        ? []
        : tabs.filter((t) => {
            if (!isTabVisible(t)) return false
            const rule = t.url ? resolveRuleForUrl(w.state.rules, t.url) : null
            return rule && w.state.runtime[rule.id]?.session?.status === 'active'
          })
      w.after.push(async () => {
        for (const t of inject) await this.deps.platform.injectOverlay(t.id)
        for (const rule of transitioned) {
          for (const t of await this.tabsOfRule(w, rule)) await this.deps.platform.sendToTab(t.id, { type: 'state-changed' })
        }
      })
    })
  }

  /**
   * 兜底拦截:标签页地址变化后,如果命中了需要守门或已锁定的规则,就在这里送去守门页或拦截页。
   * 重定向规则只对经过网络栈的主框架导航生效,会漏掉两类情况:
   * - 由 Service Worker 接管导航的网站(如 x.com),重定向规则不会被触发
   * - 单页应用内部的跳转(history.pushState),根本不发网络请求
   * 映射与 buildDnrRules 保持一致:已锁定 → 拦截页;有进行中的会话 → 放行;其他 → 守门页。
   */
  guardTab(tabId: number, url: string): Promise<void> {
    return this.run((w) => {
      const rule = resolveRuleForUrl(w.state.rules, url)
      if (!rule) return
      const rt = w.state.runtime[rule.id]
      const locked = rt?.lockedUntil !== undefined && rt.lockedUntil > w.now
      if (!locked && rt?.session?.status === 'active') return
      this.queueGuardTab(w, tabId, url, rule.id, locked ? 'blocked' : 'gate')
    })
  }

  /** 点击目标询问通知正文:清掉通知并切回该规则对应的标签页,让用户在浮层里回答 */
  openCheckInNotification(ruleId: string): Promise<void> {
    return this.run((w) => {
      const rule = this.activeRule(w, ruleId)
      w.after.push(async () => {
        await this.deps.platform.clearNotify(`checkin:${ruleId}`)
        if (!rule) return
        const tabs = await this.tabsOfRule(w, rule)
        const target = tabs[0]
        if (!target) return
        await this.deps.platform.focusTab(target.id)
        await this.deps.platform.injectOverlay(target.id)
        await this.deps.platform.sendToTab(target.id, { type: 'state-changed' })
      })
    })
  }

  // ---------------------------------------------------------------- 配置命令

  saveRule(draft: GuardRule): Promise<{ ok: true; rule: GuardRule } | Failure> {
    return this.run((w) => {
      const v = validateRuleDraft(draft, w.state.rules)
      if (!v.ok) return { ok: false, error: v.error, detail: v.detail } as Failure
      const current = w.state.rules.find((r) => r.id === v.rule.id)
      const next: GuardRule = dropLegacyRule({ ...v.rule, updatedAt: w.now, deviceId: w.state.deviceId })
      // 没有任何实际变化时保留原样,避免无意义地刷新 updatedAt
      const unchanged =
        !!current && deepEqual({ ...next, updatedAt: current.updatedAt, deviceId: current.deviceId }, current)
      const saved = unchanged && current ? current : next
      if (current) w.state.rules = w.state.rules.map((r) => (r.id === saved.id ? saved : r))
      else w.state.rules = [...w.state.rules, saved]
      if (!unchanged) w.dirty = true
      // 修改立即生效:规则被停用或删除时,结束它的进行中会话并撤销拦截
      this.reconcileRuntime(w)
      return { ok: true, rule: saved }
    })
  }

  saveSettings(draft: Settings): Promise<{ ok: true; settings: Settings } | Failure> {
    return this.run((w) => {
      if (typeof draft.notificationsEnabled !== 'boolean') {
        return { ok: false, error: 'invalid_value', detail: 'notificationsEnabled' } as Failure
      }
      let next = w.state.settings
      if (draft.notificationsEnabled !== next.notificationsEnabled) {
        next = { ...next, notificationsEnabled: draft.notificationsEnabled, updatedAt: w.now, deviceId: w.state.deviceId }
        w.state.settings = next
        w.dirty = true
      }
      return { ok: true, settings: next }
    })
  }

  exportData(): Promise<{ json: string }> {
    return this.run((w) => {
      // iOS 与鸿蒙的目标为仅本设备不透明 token,导出时过滤掉
      const rules = w.state.rules.map((r) => ({
        ...r,
        targets: r.targets.filter((tg) => tg.kind !== 'ios' && tg.kind !== 'harmony'),
      }))
      const payload = {
        version: 1,
        exportedAt: w.now,
        rules,
        sessions: w.state.sessions,
        settings: w.state.settings,
      }
      return { json: JSON.stringify(payload, null, 2) }
    })
  }

  importData(json: string): Promise<{ ok: true; rules: number; sessions: number } | Failure> {
    return this.run((w) => {
      let raw: unknown
      try {
        raw = JSON.parse(json)
      } catch {
        return { ok: false, error: 'invalid_json' } as Failure
      }
      if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) {
        return { ok: false, error: 'invalid_json' } as Failure
      }
      const data = raw as { version?: unknown; rules?: unknown; sessions?: unknown; settings?: unknown }
      const rawRules = data.rules ?? []
      const rawSessions = data.sessions ?? []
      if (!Array.isArray(rawRules) || !Array.isArray(rawSessions)) {
        return { ok: false, error: 'invalid_json' } as Failure
      }
      // 旧版本导出的数据里可能带着已移除的冷静期字段和旧的会话状态,先迁移再整批校验
      const rules = rawRules.map((r) => (typeof r === 'object' && r !== null ? dropLegacyRule(r as GuardRule) : r))
      const sessions = rawSessions.map((s) => (typeof s === 'object' && s !== null ? migrateSession(s as Session) : s))
      const settings =
        data.settings !== undefined && typeof data.settings === 'object' && data.settings !== null
          ? dropLegacySettings(data.settings as Settings)
          : data.settings
      if (!isValidImportPayload({ version: data.version, rules, sessions, settings })) {
        return { ok: false, error: 'invalid_json' } as Failure
      }

      w.state.rules = mergeRules(w.state.rules, rules as GuardRule[])
      w.state.sessions = mergeSessions(w.state.sessions, sessions as Session[])
      if (settings !== undefined) w.state.settings = mergeSettings(w.state.settings, settings as Settings)
      w.dirty = true
      this.reconcileRuntime(w)
      return { ok: true, rules: rules.length, sessions: sessions.length }
    })
  }

  // ---------------------------------------------------------------- 内部:串行执行

  private run<T>(fn: (w: Work) => T | Promise<T>): Promise<T> {
    const task = this.queue.then(async () => {
      const now = this.deps.now()
      const state = await loadState(this.deps.store, now, this.deps.uuid)
      const w: Work = { state, now, dirty: false, after: [] }
      this.settleAll(w)
      const result = await fn(w)
      await this.commit(w)
      return result
    })
    this.queue = task.then(
      () => undefined,
      () => undefined,
    )
    return task
  }

  /** 对规则执行一个命令,把 rejected 效果转换成失败结果 */
  private command(
    ruleId: string,
    fn: (w: Work, rule: GuardRule) => FsmResult,
  ): Promise<{ ok: true; suggestLeave: boolean } | Failure> {
    return this.run((w) => {
      const rule = this.activeRule(w, ruleId)
      if (!rule) return { ok: false, error: 'not_found' } as Failure
      const res = fn(w, rule)
      const rejected = res.effects.find((e) => e.type === 'rejected')
      if (rejected && rejected.type === 'rejected') return { ok: false, error: rejected.reason } as Failure
      return { ok: true, suggestLeave: res.effects.some((e) => e.type === 'suggestLeave') }
    })
  }

  private activeRule(w: Work, ruleId: string): GuardRule | undefined {
    return w.state.rules.find((r) => r.id === ruleId && isActiveRule(r))
  }

  private ctx(w: Work) {
    return { deviceId: w.state.deviceId, tzOffsetMin: this.deps.tzOffsetMin() }
  }

  /** 规则被禁用、删除或不存在时,结束它的进行中会话并清除运行态 */
  private reconcileRuntime(w: Work): void {
    for (const ruleId of Object.keys(w.state.runtime)) {
      const rule = w.state.rules.find((r) => r.id === ruleId)
      if (rule && isActiveRule(rule)) continue
      const s = w.state.runtime[ruleId].session
      if (s && s.status === 'active') {
        const { awaitingAnswerSince: _a, ...rest } = s
        w.state.sessions.push({
          ...rest,
          status: 'ended',
          endedAt: w.now,
          updatedAt: w.now,
          deviceId: w.state.deviceId,
        })
      }
      delete w.state.runtime[ruleId]
      w.after.push(() => this.deps.platform.clearNotify(`checkin:${ruleId}`))
      w.dirty = true
    }
  }

  /** 把截至当前已经发生的时间相关转移补上 */
  private settleAll(w: Work): void {
    for (const rule of w.state.rules) {
      if (!isActiveRule(rule) || !w.state.runtime[rule.id]) continue
      this.stepRule(w, rule, { type: 'tick', at: w.now })
    }
  }

  /** 对规则执行状态机事件,保存运行态并登记效果的后续处理 */
  private stepRule(w: Work, rule: GuardRule, event: FsmEvent): FsmResult {
    const prev = w.state.runtime[rule.id] ?? { ruleId: rule.id }
    const res = step(prev, rule, event, this.ctx(w))
    const keep = res.runtime.session || res.runtime.lockedUntil !== undefined || res.runtime.emergencyDay
    if (keep) {
      if (!deepEqual(prev, res.runtime)) {
        w.state.runtime[rule.id] = res.runtime
        w.dirty = true
      }
    } else if (w.state.runtime[rule.id]) {
      delete w.state.runtime[rule.id]
      w.dirty = true
    }
    this.queueEffects(w, rule, event, res.effects)
    return res
  }

  private queueEffects(w: Work, rule: GuardRule, event: FsmEvent, effects: FsmEffect[]): void {
    // 询问被回答后,不管是在浮层还是通知上回答的,残留的询问通知都要撤掉
    if (event.type === 'answer' && !effects.some((e) => e.type === 'rejected')) {
      w.after.push(() => this.deps.platform.clearNotify(`checkin:${rule.id}`))
    }
    for (const e of effects) {
      switch (e.type) {
        case 'sessionEnded': {
          w.state.sessions.push(e.session)
          w.dirty = true
          w.after.push(() => this.deps.platform.clearNotify(`checkin:${rule.id}`))
          // 用户在页面里主动结束(回答完成/放弃、主动结束)时,把标签页带回守门页;
          // 离开超过宽限期(如锁屏后)自动结束时也要把仍停留在受控页面的标签页带回守门页
          if (event.type === 'answer' || event.type === 'finish') {
            const status = e.session.status
            w.after.push(() => this.redirectTabs(w, rule, 'gate', { ended: status }))
          } else if (e.session.status === 'ended') {
            w.after.push(() => this.redirectTabs(w, rule, 'gate'))
          }
          break
        }
        case 'block':
          if (e.reason === 'expired') w.after.push(() => this.redirectTabs(w, rule, 'blocked'))
          break
        case 'promptCheckIn':
          w.after.push(() => this.deliverPrompt(w, rule))
          break
        default:
          break
      }
    }
  }

  // ---------------------------------------------------------------- 内部:副作用

  private queueGuardTab(w: Work, tabId: number, url: string, ruleId: string, page: PageName): void {
    w.after.push(async () => {
      // 排队期间标签页可能已经换了地址(比如重定向规则或 redirectTabs 已经生效),那就不用再处理
      const tab = (await this.deps.platform.listTabs()).find((t) => t.id === tabId)
      if (tab?.url !== url) return
      const base = this.deps.platform.extensionUrl(`${page}.html`)
      await this.deps.platform.navigateTab(tabId, buildPageUrl(base, ruleId, url))
    })
  }

  /**
   * 兜底拦截已打开但不再放行的标签页(如锁屏唤醒、宽限期结束或 Service Worker 重启后):
   * DNR 规则只拦截新导航,不会影响已经加载好的标签页。
   * 只处理各窗口的当前标签页或正在发声的标签页,避免无谓刷新后台静默标签页;
   * 切到后台标签页时会触发 tabsChanged,届时再拦截。
   */
  private guardOpenTabs(w: Work, tabs: TabInfo[]): void {
    const targets: Array<{ tabId: number; url: string; ruleId: string; page: PageName }> = []
    for (const tab of tabs) {
      if (!tab.url || (!tab.active && tab.audible !== true)) continue
      const rule = resolveRuleForUrl(w.state.rules, tab.url)
      if (!rule) continue
      const rt = w.state.runtime[rule.id]
      const locked = rt?.lockedUntil !== undefined && rt.lockedUntil > w.now
      if (!locked && rt?.session?.status === 'active') continue
      targets.push({ tabId: tab.id, url: tab.url, ruleId: rule.id, page: locked ? 'blocked' : 'gate' })
    }
    if (targets.length === 0) return
    w.after.push(async () => {
      const current = await this.deps.platform.listTabs()
      for (const item of targets) {
        const tab = current.find((t) => t.id === item.tabId)
        if (tab?.url !== item.url) continue
        const base = this.deps.platform.extensionUrl(`${item.page}.html`)
        await this.deps.platform.navigateTab(item.tabId, buildPageUrl(base, item.ruleId, item.url))
      }
    })
  }

  private tabBelongsTo(w: Work, tab: TabInfo, rule: GuardRule): boolean {
    if (!tab.url) return false
    if (resolveRuleForUrl(w.state.rules, tab.url)?.id === rule.id) return true
    // 守门页和拦截页属于对应规则的流程(开始会话后、跳回原地址前不应被当成“离开”)
    for (const page of ['gate', 'blocked'] as const) {
      const base = this.deps.platform.extensionUrl(`${page}.html`)
      if (tab.url.startsWith(base)) {
        try {
          return parsePageParams(tab.url).ruleId === rule.id
        } catch {
          return false
        }
      }
    }
    return false
  }

  private async tabsOfRule(w: Work, rule: GuardRule): Promise<TabInfo[]> {
    const tabs = await this.deps.platform.listTabs()
    return tabs.filter((t) => t.url && resolveRuleForUrl(w.state.rules, t.url)?.id === rule.id)
  }

  private async redirectTabs(
    w: Work,
    rule: GuardRule,
    page: PageName,
    extra: Record<string, string> = {},
  ): Promise<void> {
    const base = this.deps.platform.extensionUrl(`${page}.html`)
    for (const tab of await this.tabsOfRule(w, rule)) {
      await this.deps.platform.navigateTab(tab.id, buildPageUrl(base, rule.id, tab.url as string, extra))
    }
  }

  /** 弹出目标询问:命中的标签页里显示浮层;没有可见的目标标签页时发通知兜底 */
  private async deliverPrompt(w: Work, rule: GuardRule): Promise<void> {
    const session = w.state.runtime[rule.id]?.session
    const tabs = await this.tabsOfRule(w, rule)
    for (const t of tabs) {
      await this.deps.platform.injectOverlay(t.id)
      await this.deps.platform.sendToTab(t.id, { type: 'state-changed' })
    }
    const visible = tabs.some(isTabVisible)
    if (!visible && w.state.settings.notificationsEnabled) {
      // Service Worker 刚被唤醒时语言偏好可能还没读完,等它读完再取文案
      await localeReady
      await this.deps.platform.notify({
        id: `checkin:${rule.id}`,
        title: t('notify.title', { rule: rule.name }),
        message: session?.goalText ?? '',
        buttons: [t('notify.done'), t('notify.notYet')],
      })
    }
  }

  private gateInfo(w: Work, rule: GuardRule): GateInfo {
    const tz = this.deps.tzOffsetMin()
    const today = localDayKey(w.now, tz)
    // 全部规则今天的会话:已结束的加上各规则进行中的
    const active = Object.values(w.state.runtime)
      .map((r) => r.session)
      .filter((s): s is Session => !!s && s.status === 'active')
    const allToday = [...w.state.sessions, ...active].filter((s) => localDayKey(s.startedAt, tz) === today)
    const todays = allToday.filter((s) => s.ruleId === rule.id)
    const sumMinutes = (list: Session[]) => list.reduce((sum, s) => sum + usedMs(s, w.now), 0) / 60000
    const minutes = sumMinutes(todays)
    const first = rule.targets.find((t) => t.kind === 'web')
    return {
      ruleName: rule.name,
      mode: rule.mode,
      durationOptionsMin: rule.durationOptionsMin,
      defaultDurationMin: rule.defaultDurationMin,
      checkInOptionsMin: allowedCheckInOptions(rule),
      defaultCheckInMin: rule.checkInIntervalMin,
      goalMinLength: GOAL_MIN_LENGTH,
      host: first?.label ?? first?.value ?? rule.name,
      todayCount: todays.length,
      todayMinutes: Math.round(minutes),
      todayTotalCount: allToday.length,
      todayTotalMinutes: Math.round(sumMinutes(allToday)),
    }
  }

  // ---------------------------------------------------------------- 内部:落盘与对账

  private computeWake(w: Work): number | null {
    const candidates: number[] = []
    for (const rule of w.state.rules) {
      const rt = w.state.runtime[rule.id]
      if (rt && isActiveRule(rule)) {
        const at = nextWakeAt(rt, rule)
        if (at !== null) candidates.push(at)
      }
    }
    if (candidates.length === 0) return null
    return Math.max(Math.min(...candidates), w.now + MIN_WAKE_DELAY_MS)
  }

  private async commit(w: Work): Promise<void> {
    const cutoff = w.now - HISTORY_DAYS * DAY_MS
    const before = w.state.sessions.length
    w.state.sessions = w.state.sessions.filter((s) => (s.endedAt ?? s.startedAt) >= cutoff)
    if (w.state.sessions.length > HISTORY_MAX) w.state.sessions = w.state.sessions.slice(-HISTORY_MAX)
    if (w.state.sessions.length !== before) w.dirty = true

    if (w.dirty) await saveState(this.deps.store, w.state)

    const pages = {
      gate: this.deps.platform.extensionUrl('gate.html'),
      blocked: this.deps.platform.extensionUrl('blocked.html'),
    }
    const dnr = buildDnrRules(w.state.rules, w.state.runtime, w.now, pages)
    const dnrJson = JSON.stringify(dnr)
    if (dnrJson !== this.lastDnr) {
      await this.deps.platform.setRedirectRules(dnr)
      this.lastDnr = dnrJson
    }

    const wake = this.computeWake(w)
    if (wake !== this.lastWake) {
      await this.deps.platform.scheduleWake(wake)
      this.lastWake = wake
    }

    for (const task of w.after) {
      try {
        await task()
      } catch (err) {
        console.warn('[engine] 副作用执行失败', err)
      }
    }
  }
}