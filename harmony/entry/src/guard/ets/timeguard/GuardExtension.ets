import { TimeGuardExtensionAbility } from '@kit.ScreenTimeGuardKit'
import { common } from '@kit.AbilityKit'
import { InboxEntry, InboxKind, Logger, NoticeAction, logE, logI, logW, noticeActionOf } from '@focusgate/core'
import { InboxStore } from 'entry/ets/store/InboxStore'
import { publishAlert } from 'entry/ets/notify/Notifier'
import { AppLog } from 'entry/ets/log/AppLog'

// guard 产物里的守护扩展:策略生效 / 失效、用户授予 / 撤销授权时由系统拉起这个独立轻量子进程。
// 它不能唤醒主进程,所以只把事件写进 inbox 目录,由主进程下次启动或回前台时合并。
// 由根 hvigorfile.ts 仅在 guard product 注入 extensionAbilities 声明,soft 产物不含它。
// module.json 的 srcEntry 按 src/main 解析并只认 main 源集,所以声明指向 main 的 TimeGuardExtAbility.ets,
// 由它再经模块路径转发到这里;模块路径会优先解析到 guard 源集,soft 产物里则是 main 的空占位。
// 本进程的诊断日志写在 filesDir/logs/ext*.log(与主进程的 focusgate*.log 分开,不会两个进程写同一个文件)。

const LOG_TAG: string = 'ext'
/** 实验室(Lab 页)创建的策略名前缀:扩展会尝试发通知并把结果记入 note,用于真机验证 */
const LAB_PREFIX: string = 'lab_'

export default class GuardExtension extends TimeGuardExtensionAbility {
  async onStart(strategyName: string): Promise<void> {
    await this.record('start', strategyName)
  }

  async onStop(strategyName: string): Promise<void> {
    await this.record('stop', strategyName)
  }

  async onUserAuthSwitchOn(): Promise<void> {
    await this.record('authOn', '')
  }

  async onUserAuthSwitchOff(): Promise<void> {
    await this.record('authOff', '')
  }

  /**
   * 实测:扩展进程在回调开始后约 30 毫秒就会被系统回收,即使 onStart 返回的 Promise 还没结束。
   * 所以事件必须在第一个 await 之前同步写进 inbox;通知只能尽力而为:先发起(IPC 立即出发),
   * 再同步写文件,最后才 await 结果,且不能依赖它一定完成。日志同样是同步写文件,不用异步队列。
   */
  private async record(kind: InboxKind, name: string): Promise<void> {
    // SDK 里 TimeGuardExtensionContext 的声明没有带出 Context 的成员,运行时它就是 ExtensionContext(继承 Context)
    const context = this.context as Object as common.Context
    const log = AppLog.open(context.filesDir, 'ext')
    const store = new InboxStore(context.filesDir, log)
    const begin = Date.now()
    logI(log, LOG_TAG, `callback ${kind} name=${name === '' ? '-' : name}`)
    const isLab = name.startsWith(LAB_PREFIX)
    // 每次用不同的通知 ID,方便在系统日志里逐条统计是否真的发出
    const labId = 9000 + (begin % 900)
    let pending: Promise<string> | undefined = undefined
    if (kind === 'start' && isLab) {
      pending = publishAlert(labId, 'FocusGate 实验', `策略 ${name} 已生效`, 'none', '', name)
    } else if (kind === 'start') {
      pending = this.notifyForSession(context, store, name, log)
    }
    this.append(store, { kind: kind, name: name, at: begin, note: isLab ? `dir=${store.path()} notifyId=${labId}` : '' }, log)
    logI(log, LOG_TAG, `inbox 已写入 ${kind} +${Date.now() - begin}ms notify=${pending === undefined ? 'none' : 'requested'}`)
    if (pending !== undefined && isLab) {
      const failure = await pending
      const result = failure.length === 0 ? 'notify=ok' : `notify=fail(${failure})`
      this.append(store, { kind: kind, name: name, at: Date.now(), note: `${result} +${Date.now() - begin}ms` }, log)
    } else if (pending !== undefined) {
      // 进程随时可能被回收,这条结果不一定写得出来;写得出来时能看出通知是否真的发出
      pending.then((failure: string) => {
        if (failure.length === 0) {
          logI(log, LOG_TAG, `通知已发出 name=${name} +${Date.now() - begin}ms`)
        } else {
          logW(log, LOG_TAG, `通知发送失败 name=${name}: ${failure}`)
        }
      })
    }
  }

  /**
   * 会话策略生效时发一条"确认进度"通知。用户在设置里关闭通知时不发(读旁路文件,不解析 state.json)。
   * 返回通知结果,没有发起时返回 undefined
   */
  private notifyForSession(context: common.Context, store: InboxStore, name: string, log: Logger): Promise<string> | undefined {
    const action: NoticeAction | undefined = noticeActionOf(name)
    if (action === undefined) {
      logI(log, LOG_TAG, `不发通知:不是会话策略 name=${name}`)
      return undefined
    }
    if (!store.notifyEnabled()) {
      logI(log, LOG_TAG, `不发通知:用户在设置里关闭了通知 name=${name}`)
      return undefined
    }
    const resources = context.resourceManager
    const title = resources.getStringSync($r('app.string.notify_checkin_title').id)
    const text = resources.getStringSync($r('app.string.notify_checkin_text').id)
    return publishAlert(noticeIdOf(name), title, text, action, '', name)
  }

  private append(store: InboxStore, entry: InboxEntry, log: Logger): void {
    try {
      store.append(entry)
    } catch (err) {
      logE(log, LOG_TAG, `写 inbox 失败 kind=${entry.kind}: ${(err as Error).message}`)
    }
  }
}

/** 由策略名得到稳定的通知 ID,同一策略重复回调只会覆盖同一条通知 */
function noticeIdOf(name: string): number {
  let hash = 7
  for (let i = 0; i < name.length; i++) {
    hash = (hash * 31 + name.charCodeAt(i)) % 90000
  }
  return 10000 + hash
}
