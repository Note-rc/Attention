import { CheckInAnswer, CheckInRecord, FORCE_END_NOT_DONE_COUNT, FsmEffect, GuardRule, Session } from '@focusgate/core'
import { AppController, CommandResult } from '../../app/AppController'
import { COLOR_DANGER, COLOR_MUTED, PageHeader, errorRes, hostContextOf } from './Common'

/**
 * 目标进度询问页:回答目标完成了吗;连续多次没完成时建议放下
 * ruleId: 规则 ID
 * fromSystem: 是否由通知拉起
 * pathStack: 外层导航栈
 */
@Component
export struct CheckInView {
  ruleId: string = ''
  fromSystem: boolean = false
  pathStack: NavPathStack = new NavPathStack()
  @State goalText: string = ''
  @State streak: number = 0
  @State maxNotDone: number = 3
  @State prompting: boolean = false
  @State errorCode: string = ''
  @State busy: boolean = false

  aboutToAppear(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    this.prompting = controller.phaseOfRule(this.ruleId) === 'checkIn'
    const session: Session | undefined = controller.getState().runtime[this.ruleId]?.session
    const rule: GuardRule | undefined = controller.ruleCopy(this.ruleId)
    if (session === undefined || rule === undefined) {
      this.prompting = false
      return
    }
    this.goalText = session.goalText
    this.maxNotDone = rule.maxNotDoneCount
    let streak = 0
    const records: CheckInRecord[] = session.checkIns
    for (let i = records.length - 1; i >= 0 && records[i].answer === 'notYet'; i--) {
      streak++
    }
    this.streak = streak
  }

  private leave(): void {
    if (this.fromSystem) {
      hostContextOf(this.getUIContext()).terminateSelf()
    } else {
      this.pathStack.pop()
    }
  }

  private async answer(answer: CheckInAnswer): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined || this.busy) return
    this.busy = true
    const result: CommandResult = await controller.answer(this.ruleId, answer)
    this.busy = false
    if (!result.ok) {
      this.errorCode = result.reason
      return
    }
    if (result.effects.some((effect: FsmEffect) => effect.type === 'suggestLeave')) {
      this.suggestLeave()
      return
    }
    this.leave()
  }

  private suggestLeave(): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.checkin_leave_title'),
      message: $r('app.string.checkin_leave_body'),
      autoCancel: false,
      primaryButton: {
        value: $r('app.string.checkin_leave'),
        action: () => {
          this.giveUp()
        },
      },
      secondaryButton: {
        value: $r('app.string.checkin_stay'),
        action: () => {
          this.leave()
        },
      },
    })
  }

  private async giveUp(): Promise<void> {
    await AppController.get()?.finish(this.ruleId, 'giveUp')
    this.leave()
  }

  build() {
    NavDestination() {
      Column() {
        PageHeader({
          title: $r('app.string.checkin_title'),
          onBack: () => {
            this.leave()
          },
        })
        Column({ space: 16 }) {
          if (this.prompting) {
            Text($r('app.string.checkin_goal', this.goalText)).fontSize(18).fontWeight(FontWeight.Medium)
            if (this.streak > 0) {
              Text(
                this.streak < this.maxNotDone
                  ? $r('app.string.checkin_tip_streak', this.streak, this.maxNotDone - this.streak)
                  : $r('app.string.checkin_tip_force_end', this.streak, Math.max(1, FORCE_END_NOT_DONE_COUNT - this.streak)),
              )
                .fontSize(13)
                .fontColor(COLOR_MUTED)
            }
            Button($r('app.string.checkin_done'), { type: ButtonType.Normal })
              .width('100%')
              .height(48)
              .borderRadius(24)
              .onClick(() => {
                this.answer('done')
              })
            Button($r('app.string.checkin_not_yet'), { type: ButtonType.Normal })
              .width('100%')
              .height(48)
              .borderRadius(24)
              .fontColor('#0A59F7')
              .backgroundColor('#E8EEFD')
              .onClick(() => {
                this.answer('notYet')
              })
            Button($r('app.string.checkin_give_up'), { type: ButtonType.Normal })
              .width('100%')
              .height(48)
              .borderRadius(24)
              .fontColor('#555555')
              .backgroundColor('#EEEEEE')
              .onClick(() => {
                this.answer('giveUp')
              })
          } else {
            Text($r('app.string.err_no_prompt')).fontSize(16).fontColor(COLOR_MUTED)
          }
          if (this.errorCode.length > 0) {
            Text(errorRes(this.errorCode, '')).fontSize(14).fontColor(COLOR_DANGER)
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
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
}
