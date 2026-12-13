import { common } from '@kit.AbilityKit'
import { RouteTarget } from '@focusgate/core'

// 界面共用的小工具:页面参数、时间 / 时长格式、枚举与错误码到字符串资源的映射、通用控件。
// 文字全部走 $r('app.string.*'),随系统语言切换(base / zh_CN / en_US)。

/** 页面名,与 Navigation 的 navDestination 映射一一对应 */
export const PAGE_RULE: string = 'rule'
export const PAGE_GATE: string = 'gate'
export const PAGE_BLOCKED: string = 'blocked'
export const PAGE_CHECKIN: string = 'checkIn'

/** 主色与常用颜色 */
export const COLOR_PRIMARY: string = '#0A59F7'
export const COLOR_DANGER: string = '#C62828'
export const COLOR_DANGER_BG: string = '#FCE8E6'
export const COLOR_MUTED: string = '#666666'
export const COLOR_CARD: string = '#F5F5F5'
export const COLOR_NEUTRAL: string = '#555555'

/**
 * 页面参数
 * ruleId: 规则 ID,新建规则时为空串
 * fromSystem: 是否由系统拦截页 / 通知拉起,完成后应退回去而不是留在规则列表
 */
export class PageParam {
  ruleId: string
  fromSystem: boolean

  constructor(ruleId: string, fromSystem: boolean) {
    this.ruleId = ruleId
    this.fromSystem = fromSystem
  }
}

function pad(n: number): string {
  return n < 10 ? `0${n}` : `${n}`
}

/**
 * 倒计时文字:不足 1 小时为 mm:ss,否则 h:mm:ss;负数按 0
 * totalSeconds: 秒数
 */
export function clockText(totalSeconds: number): string {
  const total = Math.max(0, Math.floor(totalSeconds))
  const h = Math.floor(total / 3600)
  const m = Math.floor((total % 3600) / 60)
  const s = total % 60
  return h > 0 ? `${h}:${pad(m)}:${pad(s)}` : `${pad(m)}:${pad(s)}`
}

/**
 * 本地时间 HH:mm
 * at: 毫秒时间戳
 */
export function hmText(at: number): string {
  const d = new Date(at)
  return `${pad(d.getHours())}:${pad(d.getMinutes())}`
}

/**
 * 本地日期时间 MM-DD HH:mm
 * at: 毫秒时间戳
 */
export function dateTimeText(at: number): string {
  const d = new Date(at)
  return `${pad(d.getMonth() + 1)}-${pad(d.getDate())} ${pad(d.getHours())}:${pad(d.getMinutes())}`
}

/**
 * 时长的本地化文字资源:不足 1 分钟 / N 分钟 / N 小时 / N 小时 M 分钟
 * minutes: 分钟数
 */
export function durationRes(minutes: number): Resource {
  const m = Math.max(0, Math.round(minutes))
  if (m < 1) return $r('app.string.fmt_under_minute')
  if (m < 60) return $r('app.string.fmt_minutes', m)
  const h = Math.floor(m / 60)
  const rest = m % 60
  return rest === 0 ? $r('app.string.fmt_hours', h) : $r('app.string.fmt_hours_minutes', h, rest)
}

/** 规则模式的名称 */
export function modeRes(mode: string): Resource {
  if (mode === 'time') return $r('app.string.mode_time')
  if (mode === 'goal') return $r('app.string.mode_goal')
  return $r('app.string.mode_ask')
}

/** 严格度的名称 */
export function strictRes(strictness: string): Resource {
  if (strictness === 'none') return $r('app.string.strict_none')
  if (strictness === 'friction') return $r('app.string.strict_friction')
  return $r('app.string.strict_relaxed')
}

/** 严格度的说明 */
export function strictHintRes(strictness: string): Resource {
  if (strictness === 'none') return $r('app.string.strict_hint_none')
  if (strictness === 'friction') return $r('app.string.strict_hint_friction')
  return $r('app.string.strict_hint_relaxed')
}

/** 会话结束状态的名称 */
export function sessionStatusRes(status: string): Resource {
  if (status === 'active') return $r('app.string.status_active')
  if (status === 'expired') return $r('app.string.status_expired')
  return $r('app.string.status_ended')
}

/**
 * 校验错误码或命令拒绝原因对应的提示;冲突类错误带占用方名称
 * code: 错误码
 * detail: 细节,冲突时为占用目标的规则名
 */
export function errorRes(code: string, detail: string): Resource {
  if (code === 'name_empty') return $r('app.string.err_name_empty')
  if (code === 'name_too_long') return $r('app.string.err_name_too_long')
  if (code === 'duration_options_invalid') return $r('app.string.err_duration_options_invalid')
  if (code === 'lockout_invalid') return $r('app.string.err_lockout_invalid')
  if (code === 'interval_invalid') return $r('app.string.err_interval_invalid')
  if (code === 'grace_invalid') return $r('app.string.err_grace_invalid')
  if (code === 'max_not_done_invalid') return $r('app.string.err_max_not_done_invalid')
  if (code === 'target_duplicate') return $r('app.string.err_target_duplicate')
  if (code === 'target_conflict') return $r('app.string.err_target_conflict', detail)
  if (code === 'locked') return $r('app.string.err_locked')
  if (code === 'session_active') return $r('app.string.err_session_active')
  if (code === 'mode_not_allowed') return $r('app.string.err_mode_not_allowed')
  if (code === 'invalid_duration') return $r('app.string.err_invalid_duration')
  if (code === 'goal_too_short') return $r('app.string.err_goal_too_short')
  if (code === 'invalid_interval') return $r('app.string.err_invalid_interval')
  if (code === 'no_prompt') return $r('app.string.err_no_prompt')
  if (code === 'no_goal_session') return $r('app.string.err_no_goal_session')
  if (code === 'emergency_not_allowed') return $r('app.string.err_emergency_not_allowed')
  if (code === 'not_locked') return $r('app.string.err_not_locked')
  if (code === 'emergency_limit') return $r('app.string.err_emergency_limit')
  if (code === 'no_rule') return $r('app.string.err_no_rule')
  if (code === 'need_app') return $r('app.string.err_need_app')
  if (code === 'editor_need_app') return $r('app.string.editor_need_app')
  return $r('app.string.err_unknown')
}

/**
 * 页面的宿主 Ability 上下文,用来结束本应用并退回到上一个界面
 * ui: 组件的 UIContext
 */
export function hostContextOf(ui: UIContext): common.UIAbilityContext {
  return ui.getHostContext() as common.UIAbilityContext
}

/**
 * 把路由目标变成页面:守门 / 冷静期 / 询问;allow 与 none 没有页面,返回 false
 * stack: 导航栈
 * target: 路由目标
 * fromSystem: 是否由系统拦截页 / 通知拉起
 * replace: true 替换当前页,false 压入新页
 */
export function openTarget(stack: NavPathStack, target: RouteTarget, fromSystem: boolean, replace: boolean): boolean {
  let name = ''
  if (target.kind === 'gate') name = PAGE_GATE
  if (target.kind === 'blocked') name = PAGE_BLOCKED
  if (target.kind === 'checkIn') name = PAGE_CHECKIN
  if (name.length === 0) return false
  const param = new PageParam(target.ruleId, fromSystem)
  if (replace) {
    stack.replacePathByName(name, param, false)
  } else {
    stack.pushPathByName(name, param, true)
  }
  return true
}

/**
 * 轻提示
 * ui: 组件的 UIContext
 * message: 文字
 */
export function toast(ui: UIContext, message: ResourceStr): void {
  ui.getPromptAction().showToast({ message: message, duration: 2000 })
}

/**
 * 小标签按钮:选项行里的单个选项,选中时高亮
 * label: 文字
 * selected: 是否选中
 * active: 是否可点
 * onTap: 点击回调
 */
@Component
export struct Chip {
  label: ResourceStr = ''
  // 会随父组件状态变化的属性必须用 @Prop,普通成员只在创建时赋值一次
  @Prop selected: boolean = false
  @Prop active: boolean = true
  onTap: () => void = () => {}

  build() {
    Button(this.label, { type: ButtonType.Normal })
      .height(36)
      .fontSize(14)
      .borderRadius(18)
      .padding({ left: 14, right: 14 })
      .fontColor(this.selected ? Color.White : COLOR_PRIMARY)
      .backgroundColor(this.selected ? COLOR_PRIMARY : '#E8EEFD')
      .opacity(this.active ? 1 : 0.4)
      .enabled(this.active)
      .onClick(() => {
        this.onTap()
      })
  }
}

/**
 * 数字步进器:减 / 加按钮 + 当前值
 * value: 当前值
 * min: 最小值
 * max: 最大值
 * step: 步长
 * unit: 值的单位,min 分钟 / times 次
 * onChange: 值变化回调
 */
@Component
export struct NumberStepper {
  @Prop value: number = 0
  min: number = 0
  max: number = 100
  step: number = 1
  unit: string = 'min'
  onChange: (value: number) => void = () => {}

  private valueRes(): Resource {
    return this.unit === 'times' ? $r('app.string.fmt_times', this.value) : durationRes(this.value)
  }

  build() {
    Row({ space: 12 }) {
      Button('-', { type: ButtonType.Circle })
        .width(36)
        .height(36)
        .fontSize(20)
        .backgroundColor('#E8EEFD')
        .fontColor(COLOR_PRIMARY)
        .enabled(this.value > this.min)
        .opacity(this.value > this.min ? 1 : 0.4)
        .onClick(() => {
          this.onChange(Math.max(this.min, this.value - this.step))
        })
      Text(this.valueRes()).fontSize(16).width(110).textAlign(TextAlign.Center)
      Button('+', { type: ButtonType.Circle })
        .width(36)
        .height(36)
        .fontSize(20)
        .backgroundColor('#E8EEFD')
        .fontColor(COLOR_PRIMARY)
        .enabled(this.value < this.max)
        .opacity(this.value < this.max ? 1 : 0.4)
        .onClick(() => {
          this.onChange(Math.min(this.max, this.value + this.step))
        })
    }
  }
}

/**
 * 页面顶部标题栏:返回按钮 + 标题
 * title: 标题
 * onBack: 点击返回的回调
 */
@Component
export struct PageHeader {
  title: ResourceStr = ''
  onBack: () => void = () => {}

  build() {
    Row({ space: 8 }) {
      Button($r('app.string.common_back'), { type: ButtonType.Normal })
        .height(36)
        .fontSize(14)
        .borderRadius(18)
        .backgroundColor('#E8EEFD')
        .fontColor(COLOR_PRIMARY)
        .onClick(() => {
          this.onBack()
        })
      Text(this.title).fontSize(20).fontWeight(FontWeight.Bold).layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
    .padding({ top: 8, bottom: 8 })
  }
}
