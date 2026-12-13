import { common } from '@kit.AbilityKit'
import { router } from '@kit.ArkUI'
import { notificationManager } from '@kit.NotificationKit'
import { BusinessError } from '@kit.BasicServicesKit'
import { AppController } from '../app/AppController'
import { LabService } from '../lab/LabService'
import { InboxItem } from '../store/InboxStore'
import { notificationsAllowed, publishAlert } from '../notify/Notifier'

function pad(n: number): string {
  return n < 10 ? `0${n}` : `${n}`
}

function hms(at: number): string {
  const d = new Date(at)
  return `${pad(d.getHours())}:${pad(d.getMinutes())}:${pad(d.getSeconds())}`
}

function failText(err: Error): string {
  const code = (err as BusinessError).code
  return `${code === undefined ? '' : code + ': '}${err.message || JSON.stringify(err)}`
}

/**
 * 真机实验场(仅 guard 产物可用):验证 TimeGuardExtensionAbility 的回调、inbox 互通、扩展通知、
 * 按使用量计时等系统行为,结果记录在 docs/platform/harmony.md。
 */
@Entry
@Component
struct Lab {
  @State log: string[] = []
  @State strategies: string[] = []
  @State inboxLines: string[] = []
  @State tokenCount: number = 0
  @State lastWant: string = ''
  @State inboxPath: string = ''
  @State notifyAllowed: boolean = false
  private timerId: number = -1

  aboutToAppear(): void {
    this.refresh()
    this.timerId = setInterval(() => {
      this.refresh()
    }, 2000)
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) clearInterval(this.timerId)
  }

  private hostContext(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private service(): LabService | undefined {
    return AppController.get()?.labService()
  }

  private append(line: string): void {
    this.log = [`${hms(Date.now())} ${line}`, ...this.log].slice(0, 30)
  }

  private async refresh(): Promise<void> {
    const lab = this.service()
    const controller = AppController.get()
    if (lab === undefined || controller === undefined) return
    this.tokenCount = lab.tokens.length
    this.lastWant = controller.lastWant
    this.inboxPath = lab.inboxPath()
    this.notifyAllowed = await notificationsAllowed()
    try {
      this.strategies = await lab.list()
    } catch (err) {
      this.strategies = [`查询失败 ${failText(err as Error)}`]
    }
    try {
      const items: InboxItem[] = lab.peekInbox()
      this.inboxLines = items.map((item: InboxItem) => `${hms(item.entry.at)} ${item.entry.kind} ${item.entry.name} | ${item.entry.note}`)
    } catch (err) {
      this.inboxLines = [`读取 inbox 失败 ${failText(err as Error)}`]
    }
  }

  private async run(label: string, task: (lab: LabService) => Promise<string>): Promise<void> {
    const lab = this.service()
    if (lab === undefined) {
      this.append('当前不是 guard 产物,没有系统守护绑定')
      return
    }
    try {
      this.append(`${label}: ${await task(lab)}`)
    } catch (err) {
      this.append(`${label} 失败: ${failText(err as Error)}`)
    }
    await this.refresh()
  }

  private async requestNotify(): Promise<void> {
    try {
      await notificationManager.requestEnableNotification(this.hostContext())
      this.append('通知授权: 已允许')
    } catch (err) {
      this.append(`通知授权: ${failText(err as Error)}`)
    }
    await this.refresh()
  }

  private async mainNotify(): Promise<void> {
    const failure = await publishAlert(9002, 'FocusGate 实验', '主进程发出的测试通知', 'none', '', '')
    this.append(failure.length === 0 ? '主进程通知: 已发出' : `主进程通知失败: ${failure}`)
  }

  build() {
    Scroll() {
      Column({ space: 10 }) {
        Row() {
          Text('真机实验场').fontSize(22).fontWeight(FontWeight.Bold).layoutWeight(1)
          Button('返回').onClick(() => {
            router.back()
          })
        }.width('100%')
        Text('策略名以 lab_ 开头,与正式规则互不影响。所选应用会被实验策略限制,可随时点"删除全部"。')
          .fontSize(12).fontColor('#666666')
        Text(`通知: ${this.notifyAllowed ? '已允许' : '未允许'} · 已选应用 ${this.tokenCount} 个`).fontSize(13)
        Text(`主进程 inbox: ${this.inboxPath}`).fontSize(11).fontColor('#666666')

        Row({ space: 8 }) {
          Button('选择应用').onClick(() => {
            this.run('选择应用', (lab: LabService) => lab.pick(this.hostContext()))
          })
          Button('申请通知').onClick(() => {
            this.requestNotify()
          })
          Button('主进程通知').onClick(() => {
            this.mainNotify()
          })
        }
        Row({ space: 8 }) {
          Button('窗口策略 1+2').onClick(() => {
            this.run('窗口策略', (lab: LabService) => lab.addWindow(1, 2))
          })
          Button('窗口 ×3').onClick(() => {
            this.run('批量窗口', (lab: LabService) => lab.addWindowBatch(3))
          })
          Button('用量 1 分钟').onClick(() => {
            this.getUIContext().showAlertDialog({
              title: '确认实验 E4',
              message: '许可清单语义未验证,可能限制所选应用以外的应用。出问题请点"删除全部"。',
              primaryButton: { value: '取消', action: () => {} },
              secondaryButton: {
                value: '开始',
                action: () => {
                  this.run('用量策略', (lab: LabService) => lab.addUsage(1))
                },
              },
            })
          })
        }
        Row({ space: 8 }) {
          Button('停止全部').onClick(() => {
            this.run('停止全部', (lab: LabService) => lab.stopAll())
          })
          Button('删除全部').fontColor('#C62828').backgroundColor('#FCE8E6').onClick(() => {
            this.run('删除全部', (lab: LabService) => lab.removeAll())
          })
          Button('清空 inbox').onClick(() => {
            this.service()?.clearInbox()
            this.refresh()
          })
        }

        Text('系统里的实验策略').fontSize(14).fontWeight(FontWeight.Medium)
        ForEach(this.strategies, (line: string) => {
          Text(line).fontSize(12)
        }, (line: string, index: number) => `s${index}_${line}`)

        Text('扩展写入的 inbox').fontSize(14).fontWeight(FontWeight.Medium)
        ForEach(this.inboxLines, (line: string) => {
          Text(line).fontSize(12)
        }, (line: string, index: number) => `i${index}_${line}`)

        Text('最近一次系统拦截页 want 参数').fontSize(14).fontWeight(FontWeight.Medium)
        Text(this.lastWant.length === 0 ? '(无)' : this.lastWant).fontSize(12)

        Text('操作日志').fontSize(14).fontWeight(FontWeight.Medium)
        ForEach(this.log, (line: string) => {
          Text(line).fontSize(12).fontColor('#444444')
        }, (line: string, index: number) => `l${index}_${line}`)
      }
      .alignItems(HorizontalAlign.Start)
      .width('100%')
      .padding(16)
    }
    .width('100%')
    .height('100%')
  }
}
