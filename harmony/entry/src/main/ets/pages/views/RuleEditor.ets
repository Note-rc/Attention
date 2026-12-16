import { GuardRule, GuardTarget, harmonyTokensOf } from '@focusgate/core'
import { AppController, SaveRuleResult } from '../../app/AppController'
import {
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_MUTED,
  PageHeader,
  NumberStepper,
  errorRes,
  hostContextOf,
} from './Common'

/**
 * 规则编辑页(新建与编辑共用)。默认只露出应用和一项主参数(回看间隔上限);
 * 名称、连续未完成次数与启用开关收进默认折叠的「更多设置」
 * ruleId: 要编辑的规则 ID,空串表示新建
 * pathStack: 外层导航栈
 */
@Component
export struct RuleEditor {
  ruleId: string = ''
  pathStack: NavPathStack = new NavPathStack()
  @State isNew: boolean = true
  @State name: string = ''
  @State intervalMin: number = 15
  @State maxNotDone: number = 3
  @State ruleEnabled: boolean = true
  @State tokens: string[] = []
  @State errorCode: string = ''
  @State errorDetail: string = ''
  @State guardKit: boolean = false
  @State needsAuth: boolean = false
  @State appsLocked: boolean = false
  @State advancedOpen: boolean = false
  private base: GuardRule | undefined = undefined

  aboutToAppear(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    this.guardKit = controller.enforcerKind === 'guardKit'
    this.needsAuth = controller.isAuthorizationNeeded()
    const existing = this.ruleId.length > 0 ? controller.ruleCopy(this.ruleId) : undefined
    this.isNew = existing === undefined
    const rule = existing ?? controller.newRuleDraft('')
    this.base = rule
    this.name = rule.name
    this.intervalMin = rule.checkInIntervalMin
    this.maxNotDone = rule.maxNotDoneCount
    this.ruleEnabled = rule.enabled
    this.tokens = harmonyTokensOf(rule)
    this.appsLocked = !this.isNew && controller.phaseOfRule(rule.id) !== 'idle'
  }

  private async pickApps(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const picked = await controller.pickTokens(hostContextOf(this.getUIContext()), this.tokens)
    if (picked !== undefined) this.tokens = picked
  }

  private async authorize(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    await controller.requestAuthorization(hostContextOf(this.getUIContext()))
    this.guardKit = controller.enforcerKind === 'guardKit'
    this.needsAuth = controller.isAuthorizationNeeded()
  }

  private composeDraft(): GuardRule | undefined {
    const base = this.base
    if (base === undefined) return undefined
    const now = Date.now()
    const kept: GuardTarget[] = []
    for (const t of base.targets) {
      if (t.kind !== 'harmony' || this.tokens.indexOf(t.value) >= 0) kept.push(t)
    }
    for (const token of this.tokens) {
      let present = false
      for (const t of kept) {
        if (t.kind === 'harmony' && t.value === token) present = true
      }
      if (!present) kept.push({ kind: 'harmony', value: token, addedAt: now })
    }
    base.name = this.name
    base.targets = kept
    base.enabled = this.ruleEnabled
    base.checkInIntervalMin = this.intervalMin
    base.maxNotDoneCount = this.maxNotDone
    return base
  }

  /** 名称留空时的默认名称「规则 N」:新建时 N 是现有规则数加一,编辑时就是现有规则数 */
  private defaultName(controller: AppController): string {
    const index = controller.ruleCount() + (this.isNew ? 1 : 0)
    try {
      return hostContextOf(this.getUIContext()).resourceManager.getStringSync($r('app.string.editor_default_name').id, index)
    } catch (err) {
      // 取不到资源时退回不带语言的写法,保证名称一定不为空
      return `Rule ${index}`
    }
  }

  private async save(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    if (this.guardKit && this.tokens.length === 0) {
      this.errorCode = 'editor_need_app'
      this.errorDetail = ''
      return
    }
    // 名称收在「更多设置」里,留空就用默认名称,免得报错却看不到输入框
    if (this.name.trim().length === 0) this.name = this.defaultName(controller)
    const draft = this.composeDraft()
    if (draft === undefined) return
    const result: SaveRuleResult = await controller.saveRule(draft)
    if (!result.ok) {
      this.errorCode = result.error
      this.errorDetail = result.detail
      // 应用相关的错误在主区域就能改;其余出在折叠项里,自动展开让用户看到
      if (result.error.indexOf('target_') !== 0) this.advancedOpen = true
      return
    }
    this.pathStack.pop()
  }

  private confirmDelete(): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.rules_delete_title'),
      message: $r('app.string.rules_delete_body'),
      autoCancel: true,
      primaryButton: { value: $r('app.string.common_cancel'), action: () => {} },
      secondaryButton: {
        value: $r('app.string.common_delete'),
        fontColor: COLOR_DANGER,
        action: () => {
          this.removeRule()
        },
      },
    })
  }

  private async removeRule(): Promise<void> {
    await AppController.get()?.remove(this.ruleId)
    this.pathStack.pop()
  }

  build() {
    NavDestination() {
      Column() {
        PageHeader({
          title: this.isNew ? $r('app.string.editor_title_add') : $r('app.string.editor_title_edit'),
          onBack: () => {
            this.pathStack.pop()
          },
        })
        Scroll() {
          Column({ space: 16 }) {
            this.appsSection()
            this.primarySection()
            this.moreHeader()
            if (this.advancedOpen) {
              this.nameSection()
              this.goalSection()
              this.enabledSection()
            }
            if (this.errorCode.length > 0) {
              Text(errorRes(this.errorCode, this.errorDetail)).fontSize(14).fontColor(COLOR_DANGER)
            }
            Button($r('app.string.common_save'), { type: ButtonType.Normal })
              .width('100%')
              .height(44)
              .borderRadius(22)
              .onClick(() => {
                this.save()
              })
            if (!this.isNew) {
              Button($r('app.string.common_delete'), { type: ButtonType.Normal })
                .width('100%')
                .height(44)
                .borderRadius(22)
                .fontColor(COLOR_DANGER)
                .backgroundColor('#FCE8E6')
                .onClick(() => {
                  this.confirmDelete()
                })
            }
          }
          .width('100%')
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
  }

  @Builder
  sectionTitle(label: ResourceStr) {
    Text(label).fontSize(15).fontWeight(FontWeight.Medium)
  }

  @Builder
  nameSection() {
    Column({ space: 8 }) {
      this.sectionTitle($r('app.string.editor_name'))
      TextInput({ text: this.name, placeholder: $r('app.string.editor_name_placeholder') })
        .maxLength(30)
        .onChange((value: string) => {
          this.name = value
        })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  appsSection() {
    Column({ space: 8 }) {
      this.sectionTitle($r('app.string.editor_apps'))
      if (this.guardKit) {
        Text(this.tokens.length > 0 ? $r('app.string.rules_apps_count', this.tokens.length) : $r('app.string.rules_no_apps'))
          .fontSize(13)
          .fontColor(COLOR_MUTED)
        if (this.appsLocked) {
          Text($r('app.string.editor_apps_locked')).fontSize(13).fontColor(COLOR_MUTED)
        }
        Button(this.tokens.length > 0 ? $r('app.string.editor_adjust_apps') : $r('app.string.editor_pick_apps'), { type: ButtonType.Normal })
          .height(40)
          .borderRadius(20)
          .enabled(!this.appsLocked)
          .opacity(this.appsLocked ? 0.4 : 1)
          .onClick(() => {
            this.pickApps()
          })
      } else if (this.needsAuth) {
        Text($r('app.string.editor_apps_need_guard')).fontSize(13).fontColor(COLOR_MUTED)
        Button($r('app.string.btn_authorize'), { type: ButtonType.Normal })
          .height(40)
          .borderRadius(20)
          .onClick(() => {
            this.authorize()
          })
      } else {
        Text($r('app.string.settings_guard_off')).fontSize(13).fontColor(COLOR_MUTED)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  primarySection() {
    Column({ space: 8 }) {
      this.sectionTitle($r('app.string.editor_interval_cap'))
      this.intervalStepper()
      Text($r('app.string.editor_interval_hint')).fontSize(13).fontColor(COLOR_MUTED)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  moreHeader() {
    Row() {
      Text($r('app.string.editor_more')).fontSize(15).fontWeight(FontWeight.Medium).layoutWeight(1)
      Text(this.advancedOpen ? '▲' : '▼').fontSize(12).fontColor(COLOR_MUTED)
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(COLOR_CARD)
    .onClick(() => {
      this.advancedOpen = !this.advancedOpen
    })
  }

  @Builder
  intervalStepper() {
    NumberStepper({
      value: this.intervalMin,
      min: 5,
      max: 120,
      step: 5,
      unit: 'min',
      onChange: (value: number) => {
        this.intervalMin = value
      },
    })
  }

  @Builder
  goalSection() {
    Column({ space: 12 }) {
      this.sectionTitle($r('app.string.editor_escalate_after'))
      NumberStepper({
        value: this.maxNotDone,
        min: 1,
        max: 20,
        step: 1,
        unit: 'times',
        onChange: (value: number) => {
          this.maxNotDone = value
        },
      })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  enabledSection() {
    Row() {
      Text($r('app.string.editor_enabled')).fontSize(15).layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: this.ruleEnabled })
        .onChange((isOn: boolean) => {
          this.ruleEnabled = isOn
        })
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor(COLOR_CARD)
  }
}
