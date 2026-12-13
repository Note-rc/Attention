import { BlockedInfo, LastSession, RouteTarget } from '@focusgate/core'
import { AppController, CommandResult } from '../../app/AppController'
import {
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_MUTED,
  PageHeader,
  clockText,
  errorRes,
  hmText,
  hostContextOf,
  modeRes,
  openTarget,
  sessionStatusRes,
} from './Common'

/** friction 严格度下,二次确认前要等待的秒数 */
const FRICTION_WAIT_SEC: number = 5

/**
 * 冷静期拦截页:时间到后展示剩余冷静时间,按严格度提供"额外 5 分钟";冷静期过了可以重新选择
 * ruleId: 规则 ID
 * fromSystem: 是否由系统拦截页 / 通知拉起
 * pathStack: 外层导航栈
 */
@Component
export struct BlockedView {
  // 键与 AppController 的 STORAGE_REV 一致,每秒刷新倒计时
  @StorageProp('fgRev') @Watch('reload') rev: number = 0
  ruleId: string = ''
  fromSystem: boolean = false
  pathStack: NavPathStack = new NavPathStack()
  @State info: BlockedInfo | undefined = undefined
  @State lockSeconds: number = 0
  @State confirmStartedAt: number = 0
  @State waitLeft: number = 0
  @State errorCode: string = ''

  aboutToAppear(): void {
    this.reload()
  }

  reload(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    const info = controller.blockedInfo(this.ruleId)
    this.info = info
    const now = Date.now()
    const until = info?.lockedUntil
    this.lockSeconds = until === undefined ? 0 : Math.max(0, Math.ceil((until - now) / 1000))
    this.waitLeft = this.confirmStartedAt > 0 ? Math.max(0, FRICTION_WAIT_SEC - Math.floor((now - this.confirmStartedAt) / 1000)) : 0
  }

  private leave(): void {
    if (this.fromSystem) {
      hostContextOf(this.getUIContext()).terminateSelf()
    } else {
      this.pathStack.pop()
    }
  }

  private async emergency(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const result: CommandResult = await controller.emergencyUnlock(this.ruleId)
    if (!result.ok) {
      this.errorCode = result.reason
      return
    }
    this.leave()
  }

  private async reset(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const target: RouteTarget = await controller.openRule(this.ruleId)
    if (!openTarget(this.pathStack, target, this.fromSystem, true)) this.leave()
  }

  private onEmergencyTap(info: BlockedInfo): void {
    this.errorCode = ''
    if (info.strictness === 'relaxed') {
      this.emergency()
      return
    }
    this.confirmStartedAt = Date.now()
    this.waitLeft = FRICTION_WAIT_SEC
  }

  build() {
    NavDestination() {
      Column() {
        PageHeader({
          title: this.info?.ruleName ?? '',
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
  content(info: BlockedInfo) {
    Text(this.lockSeconds > 0 ? $r('app.string.blocked_title_locked') : $r('app.string.blocked_title_expired'))
      .fontSize(22)
      .fontWeight(FontWeight.Bold)
    if (this.lockSeconds > 0 && info.lockedUntil !== undefined) {
      Column({ space: 4 }) {
        Text(clockText(this.lockSeconds)).fontSize(40).fontWeight(FontWeight.Bold).fontColor(COLOR_DANGER)
        Text($r('app.string.blocked_unlock_at', hmText(info.lockedUntil))).fontSize(14).fontColor(COLOR_MUTED)
      }
      .width('100%')
      .padding(16)
      .borderRadius(16)
      .backgroundColor(COLOR_CARD)
    } else {
      Text($r('app.string.blocked_lock_ended')).fontSize(15)
    }
    if (info.last !== undefined) {
      this.lastSession(info.last)
    }
    if (this.lockSeconds > 0) {
      this.bypass(info)
    } else {
      Button($r('app.string.blocked_reset'), { type: ButtonType.Normal })
        .width('100%')
        .height(44)
        .borderRadius(22)
        .onClick(() => {
          this.reset()
        })
    }
    Button($r('app.string.blocked_leave'), { type: ButtonType.Normal })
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
  lastSession(last: LastSession) {
    Column({ space: 4 }) {
      Text($r('app.string.blocked_last', modeRes(last.mode === 'goal' ? 'goal' : 'time'), sessionStatusRes(last.status))).fontSize(13).fontColor(COLOR_MUTED)
      if (last.goalText !== undefined && last.goalText.length > 0) {
        Text($r('app.string.blocked_last_goal', last.goalText)).fontSize(13).fontColor(COLOR_MUTED)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  bypass(info: BlockedInfo) {
    if (info.strictness === 'none') {
      Text($r('app.string.blocked_no_bypass')).fontSize(14).fontColor(COLOR_MUTED)
    } else if (info.emergencyLeft <= 0) {
      Text($r('app.string.err_emergency_limit')).fontSize(14).fontColor(COLOR_MUTED)
    } else if (this.confirmStartedAt > 0) {
      Column({ space: 12 }) {
        Text($r('app.string.blocked_friction_hint', FRICTION_WAIT_SEC)).fontSize(14)
        Button(this.waitLeft > 0 ? $r('app.string.blocked_confirm_wait', this.waitLeft) : $r('app.string.blocked_confirm'), { type: ButtonType.Normal })
          .width('100%')
          .height(44)
          .borderRadius(22)
          .fontColor(COLOR_DANGER)
          .backgroundColor('#FCE8E6')
          .enabled(this.waitLeft <= 0)
          .opacity(this.waitLeft <= 0 ? 1 : 0.5)
          .onClick(() => {
            this.emergency()
          })
      }
      .alignItems(HorizontalAlign.Start)
    } else {
      Column({ space: 8 }) {
        Button($r('app.string.blocked_emergency'), { type: ButtonType.Normal })
          .width('100%')
          .height(44)
          .borderRadius(22)
          .fontColor(COLOR_DANGER)
          .backgroundColor('#FCE8E6')
          .onClick(() => {
            this.onEmergencyTap(info)
          })
        Text($r('app.string.blocked_emergency_left', info.emergencyLeft)).fontSize(13).fontColor(COLOR_MUTED)
      }
      .alignItems(HorizontalAlign.Start)
    }
  }
}
