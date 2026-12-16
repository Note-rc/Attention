import { LengthMetrics } from '@kit.ArkUI'
import { GateInfo } from '@focusgate/core'
import { AppController, CommandResult } from '../../app/AppController'
import { COLOR_DANGER, COLOR_MUTED, Chip, PageHeader, durationRes, errorRes, hostContextOf } from './Common'

/**
 * 守门页:打开受限应用前先停一下,写下这次的目标,选一个回头看的间隔
 * ruleId: 规则 ID
 * fromSystem: 是否由系统拦截页拉起(完成后结束本应用回到来源,而不是留在规则列表)
 * pathStack: 外层导航栈
 */
@Component
export struct GateView {
  ruleId: string = ''
  fromSystem: boolean = false
  pathStack: NavPathStack = new NavPathStack()
  @State info: GateInfo | undefined = undefined
  @State interval: number = 15
  @State goalText: string = ''
  @State errorCode: string = ''
  @State busy: boolean = false

  aboutToAppear(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    const info = controller.gateInfo(this.ruleId)
    this.info = info
    if (info === undefined) {
      this.errorCode = 'no_rule'
      return
    }
    this.interval = info.defaultCheckInMin
  }

  private leave(): void {
    if (this.fromSystem) {
      hostContextOf(this.getUIContext()).terminateSelf()
    } else {
      this.pathStack.pop()
    }
  }

  private async start(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined || this.busy) return
    this.busy = true
    const result: CommandResult = await controller.startGoal(this.ruleId, this.goalText.trim(), this.interval)
    this.busy = false
    if (!result.ok) {
      this.errorCode = result.reason
      return
    }
    this.leave()
  }

  build() {
    NavDestination() {
      Column() {
        PageHeader({
          title: this.info === undefined ? '' : $r('app.string.gate_title', this.info.ruleName),
          onBack: () => {
            this.leave()
          },
        })
        Scroll() {
          Column({ space: 16 }) {
            if (this.info !== undefined) {
              this.content(this.info)
            }
            if (this.errorCode.length > 0) {
              Text(errorRes(this.errorCode, '')).fontSize(14).fontColor(COLOR_DANGER)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ bottom: 24 })
        }
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
      .width('100%')
      .height('100%')
      .padding({ left: 16, right: 16 })
    }
    .hideTitleBar(true)
    .onBackPressed(() => {
      if (!this.fromSystem) return false
      this.leave()
      return true
    })
  }

  @Builder
  content(info: GateInfo) {
    Text($r('app.string.gate_today', info.todayCount, info.todayMinutes)).fontSize(14).fontColor(COLOR_MUTED)
    this.goalPanel(info)
    Button($r('app.string.gate_leave'), { type: ButtonType.Normal })
      .width('100%')
      .height(44)
      .borderRadius(22)
      .fontColor('#555555')
      .backgroundColor('#EEEEEE')
      .onClick(() => {
        this.leave()
      })
  }

  @Builder
  goalPanel(info: GateInfo) {
    Column({ space: 12 }) {
      Text($r('app.string.gate_goal_label')).fontSize(16).fontWeight(FontWeight.Medium)
      TextArea({ text: this.goalText, placeholder: $r('app.string.gate_goal_hint', info.goalMinLength) })
        .height(96)
        .maxLength(120)
        .onChange((value: string) => {
          this.goalText = value
        })
      Text($r('app.string.gate_interval_q')).fontSize(16).fontWeight(FontWeight.Medium)
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(info.checkInOptionsMin, (d: number) => {
          Chip({
            label: durationRes(d),
            selected: this.interval === d,
            onTap: () => {
              this.interval = d
            },
          })
        }, (d: number) => `${d}_${this.interval === d}`)
      }
      Button($r('app.string.gate_start'), { type: ButtonType.Normal })
        .width('100%')
        .height(44)
        .borderRadius(22)
        .enabled(!this.busy)
        .onClick(() => {
          this.start()
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}
