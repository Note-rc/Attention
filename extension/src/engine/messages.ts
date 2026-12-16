import type { RuntimePhase } from '@/core/fsm'
import { browser } from 'wxt/browser'
import type { CheckInAnswer, GuardRule, RejectReason, Settings } from '@/core/types'
import type { ValidationError } from './validate'

// 页面、内容脚本与 Service Worker 之间的消息协议。

export type Message =
  | { type: 'gate:open'; ruleId: string }
  | { type: 'session:startGoal'; ruleId: string; goalText: string; intervalMin: number; url?: string }
  | { type: 'session:answer'; ruleId: string; answer: CheckInAnswer }
  | { type: 'session:finish'; ruleId: string; answer: 'done' | 'giveUp' }
  | { type: 'page:getState'; url: string }
  | { type: 'page:tick' }
  | { type: 'rule:save'; draft: GuardRule }
  | { type: 'settings:save'; draft: Settings }
  | { type: 'data:export' }
  | { type: 'data:import'; json: string }

/**
 * ruleName: 规则名称
 * checkInOptionsMin: 目标询问间隔可选档位
 * defaultCheckInMin: 默认选中的询问间隔
 * goalMinLength: 目标文本最小长度
 * host: 展示用的网站名称
 * todayCount: 今天已开始的会话数(仅本规则)
 * todayMinutes: 今天已使用的分钟数(仅本规则)
 * todayTotalCount: 今天已开始的会话数(全部规则合计,含进行中的),停一下页用它提醒“今天已经投入了多少”
 * todayTotalMinutes: 今天已使用的分钟数(全部规则合计,含进行中的)
 */
export interface GateInfo {
  ruleName: string
  checkInOptionsMin: number[]
  defaultCheckInMin: number
  goalMinLength: number
  host: string
  todayCount: number
  todayMinutes: number
  todayTotalCount: number
  todayTotalMinutes: number
}

/**
 * decision: 该怎么处理(gate 展示守门页 / allow 直接放行 / none 该规则已不生效)
 * info: 守门页需要的信息,仅 gate 时有
 */
export type GateOpenResult =
  | { decision: 'gate'; info: GateInfo }
  | { decision: 'allow' }
  | { decision: 'none' }

/**
 * ruleId: 规则 ID
 * ruleName: 规则名称
 * phase: 当前阶段
 * now: Service Worker 的当前时间戳,用于校准页面时钟
 * goalText: 目标文本
 * nextCheckInAt: 下一次询问时间戳
 * awaitingAnswerSince: 正在等待回答的起始时间戳
 * leftAt: 离开目标的时间戳,未离开时为空
 * intervalMin: 当前询问间隔
 * notYetStreak: 连续“还没完成”次数
 * maxNotDoneCount: 升级提醒的上限
 */
export interface PageState {
  ruleId: string
  ruleName: string
  phase: RuntimePhase
  now: number
  goalText: string
  nextCheckInAt: number
  awaitingAnswerSince?: number
  leftAt?: number
  intervalMin: number
  notYetStreak: number
  maxNotDoneCount: number
}

/**
 * ok: 固定为 false
 * error: 失败原因
 * detail: 细节(如冲突的规则名)
 */
export type OpFailure = { ok: false; error: RejectReason | ValidationError | 'not_found' | 'invalid_json' | 'invalid_value'; detail?: string }

export type Ok<T = object> = { ok: true } & T

/**
 * 各消息类型对应的响应。answer 的 suggestLeave 表示是否触发了“建议离开”的升级提醒
 */
export interface ResponseMap {
  'gate:open': GateOpenResult
  'session:startGoal': Ok | OpFailure
  'session:answer': Ok<{ suggestLeave: boolean }> | OpFailure
  'session:finish': Ok | OpFailure
  'page:getState': PageState | null
  'page:tick': Ok
  'rule:save': Ok<{ rule: GuardRule }> | OpFailure
  'settings:save': Ok<{ settings: Settings }> | OpFailure
  'data:export': { json: string }
  'data:import': Ok<{ rules: number; sessions: number }> | OpFailure
}

export type ResponseOf<M extends Message> = ResponseMap[M['type']]

/** 向 Service Worker 发送消息并取得类型化的响应 */
export async function send<M extends Message>(message: M): Promise<ResponseOf<M>> {
  return (await browser.runtime.sendMessage(message)) as ResponseOf<M>
}
