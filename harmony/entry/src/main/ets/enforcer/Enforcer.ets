import { AppState } from '../../../core/Index'

/**
 * sync: 按当前规则与运行态同步系统拦截 / 守护策略,并清理已结束会话的历史策略(防止触达 50 条上限)
 * clear: 清除本应用写下的全部限制与策略
 * isAvailable: 运行时探测系统能力是否可用(地区、隐私空间、分身、授权状态)
 */
export interface Enforcer {
  isAvailable(): Promise<boolean>
  sync(state: AppState): Promise<void>
  clear(): Promise<void>
}

/**
 * soft 产物及能力受限设备降级使用的空操作 Enforcer:
 * 不调用受限 ACL 的 Screen Time Guard Kit,仅由界面与本地提醒配合完成状态机联调。
 */
export class SoftEnforcer implements Enforcer {
  async isAvailable(): Promise<boolean> {
    return true
  }

  async sync(_state: AppState): Promise<void> {
    // soft 产物不施加系统级限制
  }

  async clear(): Promise<void> {
    // 无需清理系统策略
  }
}
