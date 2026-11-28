import type { OpFailure } from '@/engine/messages'

const TEXT: Record<string, string> = {
  locked: '当前处于锁定期,暂时不能开始',
  session_active: '已经有进行中的会话',
  mode_not_allowed: '这条规则不支持这种模式',
  invalid_duration: '时长不在允许的档位里',
  goal_too_short: '目标写得太简单了,再具体一点',
  invalid_interval: '询问间隔不在允许的档位里',
  no_prompt: '现在没有待回答的询问',
  no_goal_session: '没有进行中的目标',
  emergency_not_allowed: '这条规则不允许紧急解锁',
  not_locked: '当前没有处于锁定期',
  emergency_limit: '今天的紧急解锁次数已经用完',
  not_found: '规则不存在,可能已被删除或停用',
  invalid_json: '数据格式不正确',
  invalid_value: '数值不合法',
  name_empty: '请填写规则名称',
  name_too_long: '规则名称最多 30 个字',
  duration_options_invalid: '至少选一个时长档位(1 到 1440 分钟)',
  lockout_invalid: '锁定时长需要在 0 到 1440 分钟之间',
  interval_invalid: '询问间隔需要在 1 到 120 分钟之间',
  grace_invalid: '离开宽限需要在 0 到 3600 秒之间',
  max_not_done_invalid: '升级提醒次数需要在 1 到 20 之间',
  target_invalid: '网址不合法',
  target_duplicate: '网址重复了',
  target_conflict: '这个网址已经在别的规则里',
  internal: '内部错误,请重试',
}

/** 把失败结果转成用户能看懂的提示 */
export function errorText(failure: OpFailure | { error: string; detail?: string }): string {
  const base = TEXT[failure.error] ?? `操作失败(${failure.error})`
  if (!failure.detail) return base
  if (failure.error === 'target_conflict') return `${base}:${failure.detail}`
  if (failure.error === 'target_invalid' || failure.error === 'target_duplicate') return `${base}:${failure.detail}`
  return base
}
