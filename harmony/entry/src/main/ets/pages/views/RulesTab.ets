import { LengthMetrics } from '@kit.ArkUI'
import { GuardRule, RouteTarget, RuntimePhase, harmonyTokensOf } from '@focusgate/core'
import { AppController } from '../../app/AppController'
import {
  COLOR_CARD,
  COLOR_DANGER,
  COLOR_DANGER_BG,
  COLOR_MUTED,
  COLOR_NEUTRAL,
  COLOR_PRIMARY,
  PAGE_RULE,
  PageParam,
  clockText,
  hostContextOf,
  openTarget,
  toast,
} from './Common'

/**
 * 规则卡片的展示数据
 * id: 规则 ID
 * name: 规则名称
 * enabled: 是否启用
 * strictness: 严格度
 * appCount: 已选应用数
 * phase: 运行阶段
 * quota: 按使用量计时的额度(分钟),0 表示按墙钟
 * seconds: 倒计时秒数:进行中为剩余时间,冷静期为剩余冷静时间,目标会话为距下次回看
 * goalText: 目标会话的目标文字
 */
interface RuleCard {
  id: string
  name: string
  enabled: boolean
  strictness: string
  appCount: number
  phase: RuntimePhase
  quota: number
  seconds: number
  goalText: string
}

/**
 * 规则页:每条规则一张卡片,显示状态、倒计时与可用操作
 * pathStack: 外层导航栈,用来打开规则编辑 / 守门 / 拦截 / 询问页
 */
@Component
export struct RulesTab {
  // 键与 AppController 的 STORAGE_REV 一致,修订号变化时重新读取状态
  @StorageProp('fgRev') @Watch('reload') rev: number = 0
  @State cards: RuleCard[] = []
  // 倒计时单独存放:卡片的 key 不含秒数,避免每秒销毁重建卡片(会吞掉按下中的点击)
  @State secondsOf: Record<string, number> = {}
  @State needsAuth: boolean = false
  @State syncError: string = ''
  @State guardKit: boolean = false
  pathStack: NavPathStack = new NavPathStack()

  aboutToAppear(): void {
    this.reload()
  }

  reload(): void {
    const controller = AppController.get()
    if (controller === undefined) return
    const state = controller.getState()
    const now = Date.now()
    const out: RuleCard[] = []
    const seconds: Record<string, number> = {}
    for (const rule of state.rules) {
      if (rule.deleted) continue
      const card = this.cardOf(controller, rule, now)
      out.push(card)
      seconds[card.id] = card.seconds
    }
    this.cards = out
    this.secondsOf = seconds
    this.needsAuth = controller.isAuthorizationNeeded()
    this.syncError = controller.lastError
    this.guardKit = controller.enforcerKind === 'guardKit'
  }

  private cardOf(controller: AppController, rule: GuardRule, now: number): RuleCard {
    const phase = controller.phaseOfRule(rule.id)
    const session = controller.getState().runtime[rule.id]?.session
    const quota = controller.usageQuota(rule.id) ?? 0
    let seconds = 0
    if (phase === 'timeSession' || phase === 'blocked') {
      seconds = controller.remaining(rule.id)
    } else if (phase === 'goalSession' && session !== undefined && session.nextCheckInAt !== undefined) {
      seconds = Math.max(0, Math.ceil((session.nextCheckInAt - now) / 1000))
    }
    return {
      id: rule.id,
      name: rule.name,
      enabled: rule.enabled,
      strictness: rule.strictness,
      appCount: harmonyTokensOf(rule).length,
      phase: phase,
      quota: quota,
      seconds: seconds,
      goalText: session?.goalText ?? '',
    }
  }

  private async openRule(ruleId: string): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const target: RouteTarget = await controller.openRule(ruleId)
    if (openTarget(this.pathStack, target, false, false)) return
    toast(this.getUIContext(), target.kind === 'allow' ? $r('app.string.err_session_active') : $r('app.string.err_no_rule'))
  }

  private editRule(ruleId: string): void {
    this.pathStack.pushPathByName(PAGE_RULE, new PageParam(ruleId, false), true)
  }

  private async enableRule(ruleId: string): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    const draft = controller.ruleCopy(ruleId)
    if (draft === undefined) return
    draft.enabled = true
    await controller.saveRule(draft)
  }

  private async authorize(): Promise<void> {
    const controller = AppController.get()
    if (controller === undefined) return
    await controller.requestAuthorization(hostContextOf(this.getUIContext()))
  }

  build() {
    Column() {
      Row() {
        Text($r('app.string.tab_rules')).fontSize(24).fontWeight(FontWeight.Bold).layoutWeight(1)
        Button($r('app.string.btn_new_rule'), { type: ButtonType.Normal })
          .height(36)
          .fontSize(14)
          .borderRadius(18)
          .onClick(() => {
            this.editRule('')
          })
      }
      .width('100%')
      .padding({ top: 12, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          if (this.needsAuth) {
            this.authBanner()
          }
          if (this.syncError.length > 0) {
            Text($r('app.string.rules_sync_error', this.syncError)).fontSize(13).fontColor(COLOR_DANGER)
          }
          if (this.cards.length === 0) {
            this.emptyState()
          }
          ForEach(this.cards, (card: RuleCard) => {
            this.ruleCard(card)
          }, (card: RuleCard) => `${card.id}_${card.phase}_${card.quota}_${card.enabled}_${card.appCount}_${card.name}_${card.goalText}`)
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
  authBanner() {
    Column({ space: 8 }) {
      Text($r('app.string.rules_auth_banner')).fontSize(14)
      Button($r('app.string.btn_authorize'), { type: ButtonType.Normal })
        .height(36)
        .fontSize(14)
        .borderRadius(18)
        .onClick(() => {
          this.authorize()
        })
    }
    .width('100%')
    .padding(12)
    .borderRadius(12)
    .backgroundColor('#FFF4E5')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  emptyState() {
    Column({ space: 12 }) {
      Text($r('app.string.rules_empty_title')).fontSize(18).fontWeight(FontWeight.Medium)
      Text($r('app.string.rules_empty_body')).fontSize(14).fontColor(COLOR_MUTED).textAlign(TextAlign.Center)
      Button($r('app.string.rules_add_first'), { type: ButtonType.Normal })
        .height(40)
        .borderRadius(20)
        .onClick(() => {
          this.editRule('')
        })
    }
    .width('100%')
    .padding({ top: 48, bottom: 24 })
  }

  @Builder
  ruleCard(card: RuleCard) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(card.name).fontSize(18).fontWeight(FontWeight.Medium).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        this.badge(card)
      }
      .width('100%')

      Text(card.appCount > 0 ? $r('app.string.rules_apps_count', card.appCount) : $r('app.string.rules_no_apps'))
        .fontSize(13)
        .fontColor(COLOR_MUTED)
      Text(this.statusText(card)).fontSize(14)
      if (card.goalText.length > 0 && card.phase === 'goalSession') {
        Text(card.goalText).fontSize(14).fontWeight(FontWeight.Medium)
      }
      if (card.phase === 'timeSession' && card.quota > 0) {
        Text($r('app.string.rules_usage_quota', card.quota)).fontSize(14).fontWeight(FontWeight.Medium)
        Text($r('app.string.rules_usage_hint')).fontSize(12).fontColor(COLOR_MUTED)
      }
      if (this.showCountdown(card)) {
        Row({ space: 8 }) {
          Text(this.countdownLabel(card)).fontSize(13).fontColor(COLOR_MUTED)
          Text(clockText(this.secondsOf[card.id] ?? 0)).fontSize(22).fontWeight(FontWeight.Bold).fontColor(card.phase === 'blocked' ? COLOR_DANGER : COLOR_PRIMARY)
        }
      }

      Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
        this.actions(card)
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(16)
    .backgroundColor(COLOR_CARD)
    .alignItems(HorizontalAlign.Start)
    .opacity(card.enabled ? 1 : 0.7)
  }

  @Builder
  badge(card: RuleCard) {
    if (!card.enabled) {
      this.badgeText($r('app.string.rules_badge_disabled'), COLOR_NEUTRAL, '#E0E0E0')
    } else if (card.phase === 'blocked') {
      this.badgeText($r('app.string.rules_badge_locked'), COLOR_DANGER, COLOR_DANGER_BG)
    } else if (card.phase !== 'idle') {
      this.badgeText($r('app.string.rules_badge_live'), COLOR_PRIMARY, '#E8EEFD')
    }
  }

  @Builder
  badgeText(label: ResourceStr, color: string, background: string) {
    Text(label)
      .fontSize(12)
      .fontColor(color)
      .backgroundColor(background)
      .borderRadius(10)
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
  }

  @Builder
  actions(card: RuleCard) {
    if (!card.enabled) {
      this.actionButton($r('app.string.btn_enable'), true, () => {
        this.enableRule(card.id)
      })
    } else if (card.phase === 'idle' || card.phase === 'blocked') {
      this.actionButton($r('app.string.btn_start'), true, () => {
        this.openRule(card.id)
      })
    } else if (card.phase === 'checkIn') {
      this.actionButton($r('app.string.checkin_title'), true, () => {
        this.openRule(card.id)
      })
    } else if (card.phase === 'goalSession') {
      this.actionButton($r('app.string.checkin_done'), true, () => {
        AppController.get()?.finish(card.id, 'done')
      })
      this.actionButton($r('app.string.checkin_give_up'), false, () => {
        AppController.get()?.finish(card.id, 'giveUp')
      })
    }
    this.actionButton($r('app.string.common_edit'), false, () => {
      this.editRule(card.id)
    })
    if (card.enabled && card.phase !== 'blocked') {
      this.actionButton($r('app.string.btn_stop'), false, () => {
        AppController.get()?.stop(card.id)
      })
    }
  }

  @Builder
  actionButton(label: ResourceStr, primary: boolean, onTap: () => void) {
    Button(label, { type: ButtonType.Normal })
      .height(36)
      .fontSize(14)
      .borderRadius(18)
      .padding({ left: 14, right: 14 })
      .fontColor(primary ? Color.White : COLOR_PRIMARY)
      .backgroundColor(primary ? COLOR_PRIMARY : '#E8EEFD')
      .onClick(() => {
        onTap()
      })
  }

  private statusText(card: RuleCard): Resource {
    if (!card.enabled) return $r('app.string.rules_status_disabled')
    if (card.phase === 'timeSession') return card.quota > 0 ? $r('app.string.rules_status_usage') : $r('app.string.rules_status_wall')
    if (card.phase === 'goalSession') return $r('app.string.rules_status_goal')
    if (card.phase === 'checkIn') return $r('app.string.rules_status_checkin')
    if (card.phase === 'blocked') return $r('app.string.rules_status_blocked')
    if (this.guardKit) return card.appCount > 0 ? $r('app.string.rules_status_idle') : $r('app.string.rules_status_idle_empty')
    return $r('app.string.rules_status_idle_soft')
  }

  private showCountdown(card: RuleCard): boolean {
    if (!card.enabled) return false
    if (card.phase === 'timeSession') return card.quota === 0
    return card.phase === 'blocked' || card.phase === 'goalSession'
  }

  private countdownLabel(card: RuleCard): Resource {
    if (card.phase === 'blocked') return $r('app.string.rules_cooldown_left')
    if (card.phase === 'goalSession') return $r('app.string.rules_next_check')
    return $r('app.string.rules_remaining')
  }
}
