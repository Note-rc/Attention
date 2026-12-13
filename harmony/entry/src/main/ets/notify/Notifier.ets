import { common, wantAgent } from '@kit.AbilityKit'
import { notificationManager } from '@kit.NotificationKit'
import { BusinessError } from '@kit.BasicServicesKit'

/** 通知点击后拉起的应用与入口,与 AppScope/app.json5、module.json5 保持一致 */
const BUNDLE_NAME: string = 'app.focusgate.harmony'
const ENTRY_ABILITY: string = 'EntryAbility'

/** 通知点击携带的 want 参数名:动作与规则 ID */
export const WANT_PARAM_ACTION: string = 'fgAction'
export const WANT_PARAM_RULE: string = 'fgRuleId'
/** 触发通知的守护策略名;点击后据此找到对应会话,没有则为空串 */
export const WANT_PARAM_STRATEGY: string = 'fgStrategy'

/** 通知点击后应进入的页面:blocked 到期拦截页,checkIn 目标询问页 */
export type NotifyAction = 'blocked' | 'checkIn' | 'none'

function failText(err: Error): string {
  const code = (err as BusinessError).code
  return `${code === undefined ? '' : code + ': '}${err.message}`
}

/**
 * 当前是否已被用户允许发通知
 */
export async function notificationsAllowed(): Promise<boolean> {
  try {
    return await notificationManager.isNotificationEnabled()
  } catch (err) {
    return false
  }
}

/**
 * 向用户申请通知权限(已允许时直接成功);用户拒绝返回 false
 * context: UIAbility 上下文
 */
export async function requestNotificationPermission(context: Object): Promise<boolean> {
  try {
    await notificationManager.requestEnableNotification(context as common.UIAbilityContext)
    return true
  } catch (err) {
    return false
  }
}

/**
 * 发一条系统通知,点击后拉起本应用并带上动作参数。扩展进程与主进程都可调用;
 * 需要用户已在主进程里授权通知(见 notificationManager.requestEnableNotification)。
 * id: 通知 ID,相同 ID 会覆盖旧通知
 * title: 标题
 * text: 正文
 * action: 点击后进入的页面
 * ruleId: 相关规则 ID,没有则传空串
 * strategy: 触发通知的守护策略名,没有则传空串
 * 返回空串表示成功,否则为失败原因
 */
export async function publishAlert(id: number, title: string, text: string, action: NotifyAction, ruleId: string, strategy: string): Promise<string> {
  try {
    const parameters: Record<string, Object> = {}
    parameters[WANT_PARAM_ACTION] = action
    parameters[WANT_PARAM_RULE] = ruleId
    parameters[WANT_PARAM_STRATEGY] = strategy
    const info: wantAgent.WantAgentInfo = {
      wants: [{ bundleName: BUNDLE_NAME, abilityName: ENTRY_ABILITY, parameters: parameters }],
      actionType: wantAgent.OperationType.START_ABILITY,
      requestCode: id,
      actionFlags: [wantAgent.WantAgentFlags.UPDATE_PRESENT_FLAG],
    }
    const agent = await wantAgent.getWantAgent(info)
    const request: notificationManager.NotificationRequest = {
      id: id,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: { title: title, text: text },
      },
      wantAgent: agent,
    }
    await notificationManager.publish(request)
    return ''
  } catch (err) {
    return failText(err as Error)
  }
}
