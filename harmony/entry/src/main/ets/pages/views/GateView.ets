import { LengthMetrics } from '@kit.ArkUI'
import { GateInfo } from '@focusgate/core'
import { AppController, CommandResult } from '../../app/AppController'
import { COLOR_DANGER, COLOR_MUTED, Chip, PageHeader, durationRes, errorRes, hostContextOf } from './Common'

/**
 * 守门页:打开受限应用前先停一下,选一个时长,或写下这次的目标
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
  @State goalMode: boolean = false
  @State duration: number = 15
  @State interval: number = 15
  @State goalText: string = ''
  @State errorCode: string = ''
  @State usageTimed: boolean = false
  @State busy: boolean = false

  aboutToAppear(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    const info = controller.gateInfo(this.ruleId)
    this.info = info
    this.usageTimed = controller.enforcerKind === 'guardKit'
    if (info === undefined) {
      this.errorCode = 'no_rule'
      return
    }
    this.goalMode = info.mode === 'goal'
    this.duration = info.defaultDurationMin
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
    const result: CommandResult = this.goalMode
      ? await controller.startGoal(this.ruleId, this.goalText.trim(), this.interval)
      : await controller.startTime(this.ruleId, this.duration)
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
    if (info.mode === 'ask') {
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        Chip({
          label: $r('app.string.gate_mode_time'),
          selected: !this.goalMode,
          onTap: () => {
            this.goalMode = false
          },
        })
        Chip({
          label: $r('app.string.gate_mode_goal'),
          selected: this.goalMode,
          onTap: () => {
            this.goalMode = true
          },
        })
      }
    }
    if (this.goalMode) {
      this.goalPanel(info)
    } else {
      this.timePanel(info)
    }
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
  timePanel(info: GateInfo) {
    Column({ space: 12 }) {
      Text($r('app.string.gate_how_long')).fontSize(16).fontWeight(FontWeight.Medium)
      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        ForEach(info.durationOptionsMin, (d: number) => {
          Chip({
            label: durationRes(d),
            selected: this.duration === d,
            onTap: () => {
              this.duration = d
            },
          })
        }, (d: number) => `${d}_${this.duration === d}`)
      }
      Text(this.usageTimed ? $r('app.string.gate_usage_note') : $r('app.string.gate_time_note')).fontSize(13).fontColor(COLOR_MUTED)
      Button($r('app.string.gate_start_timed', this.duration), { type: ButtonType.Normal })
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
