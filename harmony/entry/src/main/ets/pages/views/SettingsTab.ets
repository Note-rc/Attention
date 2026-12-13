import { router } from '@kit.ArkUI'
import { AppController, CommandResult } from '../../app/AppController'
import { notificationsAllowed, requestNotificationPermission } from '../../notify/Notifier'
import { COLOR_CARD, COLOR_MUTED, errorRes, hostContextOf, toast } from './Common'

/**
 * 开发试用用的规则:只保留 ID 与名称
 * id: 规则 ID
 * name: 规则名称
 */
interface TrialRule {
  id: string
  name: string
}

/** 设置页:系统守护授权、通知、语言、能力边界说明,以及仅用于真机验证的开发者区 */
@Component
export struct SettingsTab {
  // 键与 AppController 的 STORAGE_REV 一致,状态变化时重新读取
  @StorageProp('fgRev') @Watch('reload') rev: number = 0
  @State guardKit: boolean = false
  @State needsAuth: boolean = false
  @State notifyEnabled: boolean = true
  @State notifyAllowed: boolean = true
  @State labAvailable: boolean = false
  @State trialRules: TrialRule[] = []

  aboutToAppear(): void {
    this.reload()
    this.refreshNotifyAllowed()
  }

  reload(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    this.guardKit = controller.enforcerKind === 'guardKit'
    this.needsAuth = controller.isAuthorizationNeeded()
    this.notifyEnabled = controller.getState().settings.notificationsEnabled
    this.labAvailable = controller.labService() !== undefined
    const rules: TrialRule[] = []
    for (const rule of controller.getState().rules) {
      if (!rule.deleted && rule.enabled) rules.push({ id: rule.id, name: rule.name })
    }
    this.trialRules = rules
    // 系统通知授权可能在系统设置里被改动,但查询要跨进程,不必每秒一次
    if (this.rev % 10 === 0) this.refreshNotifyAllowed()
  }

  private async refreshNotifyAllowed(): Promise<void> {
    this.notifyAllowed = await notificationsAllowed()
  }

  private async authorize(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    await controller.requestAuthorization(hostContextOf(this.getUIContext()))
  }

  private async setNotify(enabled: boolean): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    await controller.setNotificationsEnabled(enabled)
    if (enabled) await this.requestPermission()
  }

  private async requestPermission(): Promise<void> {
    this.notifyAllowed = await requestNotificationPermission(hostContextOf(this.getUIContext()))
  }

  private async trial(ruleId: string): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const result: CommandResult = await controller.startTime(ruleId, 1, true)
    toast(this.getUIContext(), result.ok ? $r('app.string.settings_dev_started') : errorRes(result.reason, ''))
  }

  private openLab(): void {
    router.pushUrl({ url: 'pages/Lab' })
  }

  build() {
    Column() {
      Text($r('app.string.tab_settings')).fontSize(24).fontWeight(FontWeight.Bold).width('100%').padding({ top: 12, bottom: 8 })
      Scroll() {
        Column({ space: 12 }) {
          this.guardCard()
          this.notifyCard()
          this.infoCard($r('app.string.settings_language_title'), $r('app.string.settings_language_body'))
          this.infoCard($r('app.string.settings_limits_title'), $r('app.string.settings_limits_body'))
          this.devCard()
        }
        .width('100%')
        .padding({ bottom: 16 })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .align(Alignment.Top)
    }
    .width('100%')
    .height('100%')
    .padding({ left: 16, right: 16 })
  }

  @Builder
  card(title: ResourceStr) {
    Text(title).fontSize(16).fontWeight(FontWeight.Medium)
  }

  @Builder
  infoCard(title: ResourceStr, body: ResourceStr) {
    Column({ space: 6 }) {
      this.card(title)
      Text(body).fontSize(13).fontColor(COLOR_MUTED)
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  guardCard() {
    Column({ space: 8 }) {
      this.card($r('app.string.settings_guard_title'))
      Text(this.guardKit ? $r('app.string.settings_guard_on') : $r('app.string.settings_guard_off')).fontSize(13).fontColor(COLOR_MUTED)
      if (this.needsAuth) {
        Button($r('app.string.btn_authorize'), { type: ButtonType.Normal })
          .height(36)
          .fontSize(14)
          .borderRadius(18)
          .onClick(() => {
            this.authorize()
          })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  notifyCard() {
    Column({ space: 8 }) {
      Row() {
        this.card($r('app.string.settings_notify_title'))
        Blank()
        Toggle({ type: ToggleType.Switch, isOn: this.notifyEnabled })
          .onChange((isOn: boolean) => {
            this.notifyEnabled = isOn
            this.setNotify(isOn)
          })
      }
      .width('100%')
      Text($r('app.string.settings_notify_body')).fontSize(13).fontColor(COLOR_MUTED)
      if (this.notifyEnabled && !this.notifyAllowed) {
        Text($r('app.string.settings_notify_denied')).fontSize(13).fontColor('#C62828')
        Button($r('app.string.settings_notify_request'), { type: ButtonType.Normal })
          .height(36)
          .fontSize(14)
          .borderRadius(18)
          .onClick(() => {
            this.requestPermission()
          })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  devCard() {
    Column({ space: 8 }) {
      this.card($r('app.string.settings_dev_title'))
      Text($r('app.string.settings_dev_hint')).fontSize(13).fontColor(COLOR_MUTED)
      ForEach(this.trialRules, (rule: TrialRule) => {
        Button($r('app.string.settings_dev_trial', rule.name), { type: ButtonType.Normal })
          .height(36)
          .fontSize(14)
          .borderRadius(18)
          .onClick(() => {
            this.trial(rule.id)
          })
      }, (rule: TrialRule) => `${rule.id}_${rule.name}`)
      if (this.labAvailable) {
        Button($r('app.string.settings_dev_lab'), { type: ButtonType.Normal })
          .height(36)
          .fontSize(14)
          .borderRadius(18)
          .onClick(() => {
            this.openLab()
          })
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
  }
}
