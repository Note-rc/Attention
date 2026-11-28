import { browser } from 'wxt/browser'
import { defineContentScript } from 'wxt/utils/define-content-script'
import type { ContentScriptContext } from 'wxt/utils/content-script-context'
import { send, type PageState } from '@/engine/messages'

// 浮层:在命中会话的页面右下角显示倒计时 / 目标,到点时弹出“完成了吗?”。
// 通过 scripting.executeScript 按需注入(registration: 'runtime'),不在 manifest 里声明。

const HOST_ID = '__focus_gate_overlay__'
/** 两次叫醒后台之间的最小间隔,避免时钟有偏差时每秒都去叫 */
const KICK_MIN_GAP_MS = 2000
const RESYNC_MS = 30_000

const CSS = `
:host { all: initial; }
* { box-sizing: border-box; font-family: -apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", "Microsoft YaHei", "Segoe UI", sans-serif; }
@keyframes rise { from { opacity: 0; transform: translateY(10px) scale(0.985); } }
@keyframes fade { from { opacity: 0; } }
.badge {
  position: fixed; right: 18px; bottom: 18px; max-width: 340px;
  background: rgba(20, 19, 44, 0.84); color: #fff; border-radius: 20px;
  -webkit-backdrop-filter: blur(14px) saturate(1.4); backdrop-filter: blur(14px) saturate(1.4);
  border: 1px solid rgba(255, 255, 255, 0.12);
  padding: 10px 16px; font-size: 13px; line-height: 1.5;
  box-shadow: 0 14px 34px -10px rgba(20, 16, 80, 0.55); display: none; flex-direction: column; gap: 6px;
  animation: fade 0.25s ease-out;
}
.badge .main { display: flex; gap: 10px; align-items: baseline; }
.badge .time { font: 600 20px/1.1 ui-monospace, "SF Mono", "JetBrains Mono", Menlo, Consolas, monospace; letter-spacing: -0.02em; font-variant-numeric: tabular-nums; }
.badge .text { opacity: 0.92; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.badge .sub { opacity: 0.6; font-size: 12px; }
.badge .actions { display: none; gap: 6px; }
.badge:hover .actions { display: flex; }
.btn {
  border: 1px solid rgba(255, 255, 255, 0.28); background: rgba(255, 255, 255, 0.06); color: #fff;
  border-radius: 999px; padding: 4px 13px; font-size: 12px; font-weight: 500; cursor: pointer;
  transition: background 0.15s, border-color 0.15s, filter 0.15s;
}
.btn:hover { background: rgba(255, 255, 255, 0.18); }
.btn.primary { background: linear-gradient(180deg, #6d65ff, #4f46e5); border-color: transparent; font-weight: 600; }
.btn.primary:hover { filter: brightness(1.1); }
.backdrop {
  position: fixed; inset: 0; background: rgba(14, 12, 40, 0.56); display: none;
  -webkit-backdrop-filter: blur(6px); backdrop-filter: blur(6px);
  align-items: center; justify-content: center; padding: 20px;
  animation: fade 0.18s ease-out;
}
.dialog {
  background: #fff; color: #1b1a33; border-radius: 28px; padding: 28px;
  border: 1px solid rgba(27, 26, 51, 0.06);
  width: 100%; max-width: 440px; display: flex; flex-direction: column; gap: 16px;
  box-shadow: 0 32px 72px -20px rgba(20, 16, 80, 0.55);
  animation: rise 0.3s cubic-bezier(0.2, 0.8, 0.2, 1);
}
.dialog h2 { margin: 0; font-size: 20px; font-weight: 700; letter-spacing: -0.01em; }
.dialog .goal { font-size: 16px; font-weight: 600; line-height: 1.5; word-break: break-word; background: #ecebff; border-left: 4px solid #4f46e5; border-radius: 14px; padding: 12px 16px; }
.dialog .tip { font-size: 13px; line-height: 1.55; color: #8f5408; background: #fff2d9; border-radius: 14px; padding: 10px 14px; display: none; }
.dialog .row { display: flex; gap: 8px; flex-wrap: wrap; }
.dialog .btn { color: #1b1a33; background: #fff; border-color: #d3d2e4; padding: 10px 16px; font-size: 14px; flex: 1; }
.dialog .btn:hover { background: #eeeef6; }
.dialog .btn.primary { color: #fff; background: linear-gradient(180deg, #5b52f1, #4a41e0); border-color: transparent; box-shadow: 0 8px 18px -8px rgba(79, 70, 229, 0.85); }
.dialog .btn.ghost { background: transparent; border-color: transparent; color: #6a6985; flex: none; }
.dialog .btn.ghost:hover { background: #eeeef6; }
@media (prefers-color-scheme: dark) {
  .dialog { background: #151527; color: #ecebfa; border-color: rgba(255, 255, 255, 0.08); }
  .dialog .goal { background: #24224f; border-left-color: #8b85ff; }
  .dialog .tip { color: #f2bb5e; background: #3a2c12; }
  .dialog .btn { color: #ecebfa; background: #1d1d34; border-color: #36365a; }
  .dialog .btn:hover { background: #2e2e50; }
  .dialog .btn.primary { color: #0f0d2e; background: linear-gradient(180deg, #9a95ff, #8079ff); border-color: transparent; }
  .dialog .btn.ghost { color: #9d9cbb; background: transparent; }
  .dialog .btn.ghost:hover { background: #1d1d34; }
}
@media (prefers-reduced-motion: reduce) { * { animation: none !important; transition: none !important; } }
`

type Els = ReturnType<typeof build>

function el<K extends keyof HTMLElementTagNameMap>(tag: K, cls?: string, text?: string): HTMLElementTagNameMap[K] {
  const e = document.createElement(tag)
  if (cls) e.className = cls
  if (text !== undefined) e.textContent = text
  return e
}

function pad(n: number): string {
  return String(n).padStart(2, '0')
}

function countdown(ms: number): string {
  const t = Math.max(0, Math.ceil(ms / 1000))
  const h = Math.floor(t / 3600)
  const m = Math.floor((t % 3600) / 60)
  const s = t % 60
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`
}

function build(root: ShadowRoot) {
  const style = el('style')
  style.textContent = CSS

  const badge = el('div', 'badge')
  const main = el('div', 'main')
  const time = el('span', 'time')
  const text = el('span', 'text')
  main.append(time, text)
  const sub = el('div', 'sub')
  const actions = el('div', 'actions')
  const finishBtn = el('button', 'btn primary', '已完成')
  const giveUpBtn = el('button', 'btn', '放弃')
  actions.append(finishBtn, giveUpBtn)
  badge.append(main, sub, actions)

  const backdrop = el('div', 'backdrop')
  const dialog = el('div', 'dialog')
  const title = el('h2', undefined, '目标完成了吗?')
  const goal = el('div', 'goal')
  const tip = el('div', 'tip')
  const row = el('div', 'row')
  const doneBtn = el('button', 'btn primary', '完成了')
  const notYetBtn = el('button', 'btn', '还没')
  const abandonBtn = el('button', 'btn ghost', '放弃')
  const leaveBtn = el('button', 'btn primary', '结束并离开')
  const continueBtn = el('button', 'btn', '继续')
  leaveBtn.style.display = 'none'
  continueBtn.style.display = 'none'
  row.append(doneBtn, notYetBtn, abandonBtn, leaveBtn, continueBtn)
  dialog.append(title, goal, tip, row)
  backdrop.append(dialog)

  root.append(style, badge, backdrop)
  return {
    badge, time, text, sub, finishBtn, giveUpBtn,
    backdrop, title, goal, tip, doneBtn, notYetBtn, abandonBtn, leaveBtn, continueBtn,
  }
}

function install(ctx: ContentScriptContext) {
  document.getElementById(HOST_ID)?.remove()
  const host = el('div')
  host.id = HOST_ID
  host.style.cssText = 'all: initial; position: fixed; z-index: 2147483647; inset: auto;'
  // 正式版用 closed,页面脚本摸不到浮层;端到端测试需要穿透 shadow root,所以测试构建用 open
  const root = host.attachShadow({ mode: import.meta.env.WXT_E2E ? 'open' : 'closed' })
  const els: Els = build(root)
  document.documentElement.append(host)

  let state: PageState | null = null
  let offset = 0
  let lastKick = 0
  let suggestLeave = false

  const serverNow = () => Date.now() + offset

  const apply = (s: PageState | null) => {
    state = s
    offset = s ? s.now - Date.now() : 0
    if (!s) suggestLeave = false
    render()
  }

  const refresh = async () => {
    try {
      apply(await send({ type: 'page:getState', url: location.href }))
    } catch {
      // 扩展被重新加载后旧的内容脚本会失效,由 ctx 清理
    }
  }

  /** 叫醒后台结算到期事件,然后重新读取状态 */
  const kick = async () => {
    const now = Date.now()
    if (now - lastKick < KICK_MIN_GAP_MS) return
    lastKick = now
    try {
      await send({ type: 'page:tick' })
    } catch {
      return
    }
    await refresh()
  }

  const render = () => {
    const s = state
    if (!s) {
      els.badge.style.display = 'none'
      els.backdrop.style.display = 'none'
      return
    }
    const now = serverNow()
    els.badge.style.display = 'flex'
    if (s.mode === 'time') {
      els.time.textContent = countdown((s.deadlineAt ?? now) - now)
      els.text.textContent = s.ruleName
      els.sub.textContent = '时间到后会拦截此页面'
      els.finishBtn.style.display = 'none'
      els.giveUpBtn.style.display = 'none'
    } else {
      els.time.textContent = s.awaitingAnswerSince !== undefined ? '待回答' : countdown((s.nextCheckInAt ?? now) - now)
      els.text.textContent = s.goalText ?? ''
      els.sub.textContent = s.awaitingAnswerSince !== undefined ? '请回答“完成了吗?”' : '距离下次询问'
      els.finishBtn.style.display = ''
      els.giveUpBtn.style.display = ''
    }

    // “建议离开”的提示在回答“还没”之后出现,此时已经不是待回答阶段,所以单独用一个标记
    const asking = s.phase === 'checkIn'
    els.backdrop.style.display = asking || suggestLeave ? 'flex' : 'none'
    if (asking || suggestLeave) {
      els.title.textContent = suggestLeave ? '要不要先离开?' : '目标完成了吗?'
      els.goal.textContent = s.goalText ?? ''
      els.tip.style.display = suggestLeave ? 'block' : 'none'
      els.tip.textContent = `已经连续 ${s.notYetStreak} 次还没完成了。建议先离开,换个时间再来;留下的话,询问会更频繁。`
      els.doneBtn.style.display = suggestLeave ? 'none' : ''
      els.notYetBtn.style.display = suggestLeave ? 'none' : ''
      els.abandonBtn.style.display = suggestLeave ? 'none' : ''
      els.leaveBtn.style.display = suggestLeave ? '' : 'none'
      els.continueBtn.style.display = suggestLeave ? '' : 'none'
    }
  }

  const act = async (fn: () => Promise<unknown>) => {
    try {
      await fn()
    } finally {
      await refresh()
    }
  }

  els.finishBtn.addEventListener('click', () => act(() => send({ type: 'session:finish', ruleId: state?.ruleId ?? '', answer: 'done' })))
  els.giveUpBtn.addEventListener('click', () => act(() => send({ type: 'session:finish', ruleId: state?.ruleId ?? '', answer: 'giveUp' })))
  els.doneBtn.addEventListener('click', () => act(() => send({ type: 'session:answer', ruleId: state?.ruleId ?? '', answer: 'done' })))
  els.abandonBtn.addEventListener('click', () => act(() => send({ type: 'session:answer', ruleId: state?.ruleId ?? '', answer: 'giveUp' })))
  els.notYetBtn.addEventListener('click', () =>
    act(async () => {
      const res = await send({ type: 'session:answer', ruleId: state?.ruleId ?? '', answer: 'notYet' })
      if (res.ok && res.suggestLeave) suggestLeave = true
    }),
  )
  els.continueBtn.addEventListener('click', () => {
    suggestLeave = false
    render()
  })
  els.leaveBtn.addEventListener('click', () => act(() => send({ type: 'session:finish', ruleId: state?.ruleId ?? '', answer: 'giveUp' })))

  // 每秒刷新倒计时,到点时叫醒后台
  ctx.setInterval(() => {
    const s = state
    if (!s) return
    const now = serverNow()
    if (s.mode === 'time' && s.deadlineAt !== undefined && now >= s.deadlineAt) void kick()
    else if (s.mode === 'goal' && s.awaitingAnswerSince === undefined && s.nextCheckInAt !== undefined && now >= s.nextCheckInAt) void kick()
    else render()
  }, 1000)
  ctx.setInterval(() => void refresh(), RESYNC_MS)
  ctx.addEventListener(document, 'visibilitychange', () => {
    if (document.visibilityState === 'visible') void refresh()
  })

  const onMessage = (message: unknown) => {
    if ((message as { type?: string } | null)?.type === 'state-changed') void refresh()
  }
  browser.runtime.onMessage.addListener(onMessage)
  ctx.onInvalidated(() => {
    host.remove()
    browser.runtime.onMessage.removeListener(onMessage)
  })

  void refresh()
}

declare global {
  interface Window {
    __focusGateCtx?: ContentScriptContext
  }
}

export default defineContentScript({
  registration: 'runtime',
  // 不声明 matches:浮层只通过 scripting.executeScript 按需注入。
  // 声明的话 WXT 会把它们补进 host_permissions,安装时就会申请全部网站的权限。
  matches: [],
  main(ctx) {
    // 同一页面可能被重复注入:已有仍然有效的实例就不再创建
    const previous = window.__focusGateCtx
    if (previous && previous.isValid && document.getElementById(HOST_ID)) return
    window.__focusGateCtx = ctx
    install(ctx)
  },
})
