import { common } from '@kit.AbilityKit'
import { GuardRule, harmonyTokensOf } from '@focusgate/core'
import { AppController } from '../app/AppController'

/**
 * 联调用的最小界面:新建规则、授权、选应用、开始时间会话并观察阶段。
 * 规则的完整编辑(时长档位、锁定期、严格度等)尚未实现,先用默认值。
 */
@Entry
@Component
struct Index {
  @State rules: GuardRule[] = []
  @State phases: Record<string, string> = {}
  @State enforcerKind: string = 'soft'
  @State needsAuth: boolean = false
  @State lastError: string = ''
  private timerId: number = -1

  aboutToAppear(): void {
    this.refresh()
    this.timerId = setInterval(() => {
      this.tick()
    }, 1000)
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) clearInterval(this.timerId)
  }

  private hostContext(): common.UIAbilityContext {
    return this.getUIContext().getHostContext() as common.UIAbilityContext
  }

  private async tick(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    await controller.settleDue()
    await this.refresh()
  }

  private async refresh(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const phases: Record<string, string> = {}
    for (const rule of controller.getState().rules) {
      phases[rule.id] = controller.phaseOfRule(rule.id)
    }
    this.rules = controller.getState().rules.filter((r: GuardRule) => !r.deleted)
    this.phases = phases
    this.enforcerKind = controller.enforcerKind
    this.lastError = controller.lastError
    this.needsAuth = await controller.needsAuthorization()
  }

  private async addRule(): Promise<void> {
    await AppController.get()?.addRule()
    await this.refresh()
  }

  private async authorize(): Promise<void> {
    await AppController.get()?.requestAuthorization(this.hostContext())
    await this.refresh()
  }

  private async pickApps(ruleId: string): Promise<void> {
    await AppController.get()?.pickApps(ruleId, this.hostContext())
    await this.refresh()
  }

  private async startTime(ruleId: string): Promise<void> {
    await AppController.get()?.startTime(ruleId)
    await this.refresh()
  }

  build() {
    Column({ space: 12 }) {
      Text($r('app.string.app_name')).fontSize(24).fontWeight(FontWeight.Bold)
      Text(`拦截方式: ${this.enforcerKind === 'guardKit' ? '系统守护(Screen Time Guard Kit)' : '软拦截(无系统限制)'}`)
        .fontSize(14)
        .fontColor('#666666')
      if (this.lastError.length > 0) {
        Text(`同步异常: ${this.lastError}`).fontSize(12).fontColor('#C62828')
      }
      if (this.needsAuth) {
        Button($r('app.string.btn_authorize')).onClick(() => {
          this.authorize()
        })
      }
      Button($r('app.string.btn_new_rule')).onClick(() => {
        this.addRule()
      })
      List({ space: 8 }) {
        ForEach(
          this.rules,
          (rule: GuardRule) => {
            ListItem() {
              this.ruleCard(rule)
            }
          },
          (rule: GuardRule) => rule.id,
        )
      }
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .padding(16)
  }

  @Builder
  ruleCard(rule: GuardRule) {
    Column({ space: 8 }) {
      Text(rule.name).fontSize(18)
      Text(`阶段: ${this.phases[rule.id] ?? 'idle'}  已选应用: ${harmonyTokensOf(rule).length}`)
        .fontSize(13)
        .fontColor('#666666')
      Row({ space: 8 }) {
        if (this.enforcerKind === 'guardKit') {
          Button($r('app.string.btn_pick_apps')).onClick(() => {
            this.pickApps(rule.id)
          })
        }
        Button($r('app.string.btn_start_time')).onClick(() => {
          this.startTime(rule.id)
        })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(12)
    .backgroundColor('#F5F5F5')
    .borderRadius(8)
  }
}
