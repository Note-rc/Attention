// 诊断日志的端到端宿主机测试:用真实的 AppController / AppLog / 守护扩展 / 文件读写(Kit 换成 kit-stubs),
// 分三个独立进程复现真机上的链路——和真机一样,每个进程里 AppLog 都是全新的:
//   phase main1: 主进程建规则、开始目标会话,然后"被杀"
//   phase ext  : 守护扩展进程收到 onStart 回调,写 inbox + 发通知
//   phase main2: 主进程重启,启动时合并 inbox(usageDue),随后系统拦截页拉起、回答、停止,
//                最后检查合并后的日志内容、顺序、脱敏,以及 StateStore 的损坏文件保留
// 用法: node out.cjs <phase> <filesDir>
import assert from 'node:assert/strict'
import * as nodefs from 'node:fs'
import { goalStrategyName, phaseOf } from '../../.host-check-build/entry-guard/core/Index'
import { AppController } from '../../.host-check-build/entry-guard/entry/app/AppController'
import { AppLog } from '../../.host-check-build/entry-guard/entry/log/AppLog'
import { StateStore } from '../../.host-check-build/entry-guard/entry/store/StateStore'
import GuardExtension from '../../.host-check-build/entry-guard/entry/timeguard/GuardExtension'
import { hilogCalls, published } from './kit-stubs'

const TOKEN = 'tok-SECRET-0123456789'
const GOAL = '写完周报初稿'
const GOAL2 = '再写一段总结'

async function main(): Promise<void> {
  const phase = process.argv[2]
  const dir = process.argv[3]
  Object.assign(globalThis, {
    canIUse: () => true,
    AppStorage: { setOrCreate: () => true },
    $r: () => ({ id: 1 }),
  })
  if (phase === 'main1') return await main1(dir)
  if (phase === 'ext') return await ext(dir)
  if (phase === 'main2') return await main2(dir)
  throw new Error(`未知阶段 ${phase}`)
}

async function main1(dir: string): Promise<void> {
  const log = AppLog.open(dir, 'main')
  const controller = await AppController.init(dir, log)
  assert.equal(controller.enforcerKind, 'guardKit', '桩里授权已通过,应使用系统守护')
  const draft = controller.newRuleDraft('短视频')
  draft.targets = [{ kind: 'harmony', value: TOKEN, addedAt: 0 }]
  assert.equal((await controller.saveRule(draft)).ok, true)
  assert.equal((await controller.openRule(draft.id)).kind, 'gate', '空闲规则应守门')
  assert.equal((await controller.startGoal(draft.id, GOAL, 5)).ok, true)
  const session = controller.getState().runtime[draft.id].session!
  nodefs.writeFileSync(`${dir}/ids.json`, JSON.stringify({ ruleId: draft.id, sessionId: session.id }))
}

async function ext(dir: string): Promise<void> {
  const { sessionId } = JSON.parse(nodefs.readFileSync(`${dir}/ids.json`, 'utf8'))
  const extension = new GuardExtension() as unknown as { context: unknown; onStart(name: string): Promise<void> }
  extension.context = { filesDir: dir, resourceManager: { getStringSync: () => '通知' } }
  await extension.onStart(goalStrategyName(sessionId))
  // 通知结果在回调之后才回来(真机上这时进程多半已被回收),给微任务一个机会
  await new Promise((resolve) => setTimeout(resolve, 20))
  assert.equal(published.length, 1, '会话策略生效应发起一条通知')
  assert.ok(nodefs.existsSync(`${dir}/logs/ext.log`), '扩展进程写自己的 ext.log')
  assert.ok(!nodefs.existsSync(`${dir}/logs/focusgate.log.tmp`))
}

async function main2(dir: string): Promise<void> {
  const { ruleId, sessionId } = JSON.parse(nodefs.readFileSync(`${dir}/ids.json`, 'utf8'))
  const strategy = goalStrategyName(sessionId)
  const log = AppLog.open(dir, 'main')
  const controller = await AppController.init(dir, log)
  // 启动时已合并扩展写下的 start 事件:会话进入"等待回答"
  assert.equal(controller.phaseOfRule(ruleId), 'checkIn', '启动合并 inbox 后应处于询问阶段')

  await controller.handleWant({ bundleName: 'app.focusgate.harmony', parameters: { token: TOKEN, strategyNames: [strategy] } })
  assert.equal(controller.takeRoute()?.target.kind, 'checkIn', '系统拦截页回流应路由到询问页')

  assert.equal((await controller.answer(ruleId, 'done')).ok, true)
  assert.equal(controller.phaseOfRule(ruleId), 'idle')
  assert.equal((await controller.startGoal(ruleId, GOAL2, 5)).ok, true)
  await controller.stop(ruleId)
  assert.equal(phaseOf(controller.getState().runtime[ruleId]), 'idle')

  const text = AppLog.exportText()
  if (process.env.FG_E2E_PRINT) console.log(text)
  const lines = text.split('\n').filter((l) => l.length > 0)
  const has = (needle: string) => assert.ok(text.includes(needle), `日志里应包含: ${needle}\n----\n${text}`)

  // 三个进程:main1 / ext / main2,实例号互不相同
  const starts = lines.filter((l) => l.includes('进程启动'))
  assert.equal(starts.length, 3, `应有 3 条进程启动标记\n${text}`)
  assert.deepEqual(starts.map((l) => /role=(\w+)/.exec(l)![1]).sort(), ['ext', 'main', 'main'])
  assert.equal(new Set(starts.map((l) => /inst=(\w+)/.exec(l)![1])).size, 3)

  // 扩展进程
  has(`callback start name=${strategy}`)
  has('inbox 已写入 start')
  // 主进程重启后的合并:inbox 读到的事件带迟到时长
  has(`inbox 读到 1 条: start(${strategy}) late=`)
  assert.ok(/step rule=短视频\(\w{6}\) ev=usageDue@[\d:]+ by=inbox phase=goalSession→checkIn/.test(text), `usageDue 应由 inbox 触发\n${text}`)
  // 系统拦截页回流
  assert.ok(/want 解析 token=tok-SE strategyNames=\[fg_g_\w+\] → rule=短视频\(\w{6}\) matched=fg_g_\w+ events=\[usageDue,open\]/.test(text), `want 解析\n${text}`)
  has('want 路由 route=checkIn')
  // 会话结束原因
  has('session END reason=answer_done by=ui')
  has('session END reason=user_stop by=ui')
  has('stopRule reason=user_stop')
  // 系统限制同步的前后状态
  has('sync 期望 blocked=')
  has('sync 完成')
  has('addStrategy(fg_g_')

  // 脱敏:不写目标文字,不写 token 全文
  for (const secret of [GOAL, GOAL2, TOKEN]) assert.ok(!text.includes(secret), `日志泄露了: ${secret}`)
  // 合并后整体按时间有序
  const stamps = lines.map((l) => l.slice(0, 23))
  assert.deepEqual([...stamps].sort(), stamps, '合并后的日志必须按时间排序')
  // hilog 镜像必须带 %{public},否则内容会被系统打码
  assert.ok(hilogCalls.length > 0)
  for (const call of hilogCalls) assert.ok(call.fmt.includes('%{public}s'), `hilog 格式缺少 %{public}: ${call.fmt}`)

  // StateStore:文件损坏时保留原文件并留下日志,而不是静默当作没有存档
  const corruptDir = `${dir}/corrupt-case`
  nodefs.mkdirSync(corruptDir)
  nodefs.writeFileSync(`${corruptDir}/state.json`, '{not json')
  assert.equal(new StateStore(corruptDir, AppLog.get()).load(), undefined)
  assert.ok(nodefs.existsSync(`${corruptDir}/state.json.corrupt`), '损坏的状态文件应改名保留')
  assert.ok(!nodefs.existsSync(`${corruptDir}/state.json`))
  assert.ok(AppLog.exportText().includes('state.json 不合法'))

  // 清空
  assert.ok(AppLog.sizeBytes() > 0)
  AppLog.clearAll()
  assert.ok(AppLog.exportText().includes('日志已清空'))
  assert.ok(AppLog.exportText().split('\n').filter((l) => l.length > 0).length <= 2)
}

main().then(() => console.log(`app-log e2e ${process.argv[2]} passed`), (err) => {
  console.error(err)
  process.exit(1)
})
