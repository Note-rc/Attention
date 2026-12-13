import { describe, it, expect } from '@ohos/hypium'
import {
  AppState,
  FsmContext,
  GuardRule,
  InboxEntry,
  RuleRuntime,
  createDefaultRule,
  createDefaultSettings,
  goalStrategyName,
  inboxFileName,
  inboxToEvents,
  noticeActionOf,
  parseInboxEntry,
  parseStrategyName,
  phaseOf,
  serializeInboxEntry,
  step,
  timeStrategyName,
  usageStrategyName,
} from '../../Index'

// 扩展写下的 inbox 事件:文件格式、策略名解析,以及转成状态机事件时的幂等与时间戳语义

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const SESSION_ID = 'ab12-cd34-ef56'
const MIN = 60000

function makeRule(mode: 'time' | 'goal' | 'ask'): GuardRule {
  const rule = createDefaultRule('r1', 'dev-test', 0, '短视频')
  rule.mode = mode
  rule.lockoutMin = 30
  rule.targets = [{ kind: 'harmony', value: 'tok-a', addedAt: 0 }]
  return rule
}

function makeState(rule: GuardRule, runtime: RuleRuntime | undefined): AppState {
  const rt: Record<string, RuleRuntime> = {}
  if (runtime !== undefined) rt[rule.id] = runtime
  return { rules: [rule], runtime: rt, sessions: [], settings: createDefaultSettings('dev-test', 0), deviceId: 'dev-test' }
}

function entry(kind: 'start' | 'stop' | 'authOn' | 'authOff', name: string, at: number): InboxEntry {
  return { kind: kind, name: name, at: at, note: '' }
}

function timeState(): AppState {
  const rule = makeRule('ask')
  const rt = step({ ruleId: 'r1' }, rule, { type: 'startTime', at: 0, sessionId: SESSION_ID, durationMin: 15 }, CTX).runtime
  return makeState(rule, rt)
}

export default function guardInboxTest(): void {
  describe('inbox 文件格式', () => {
    it('序列化后可原样解析,note 缺省为空串', 0, () => {
      const original = entry('start', 'fg_t_abc', 1234)
      original.note = 'dir=/data'
      const parsed = parseInboxEntry(serializeInboxEntry(original))
      expect(parsed === undefined).assertFalse()
      expect(parsed?.kind).assertEqual('start')
      expect(parsed?.name).assertEqual('fg_t_abc')
      expect(parsed?.at).assertEqual(1234)
      expect(parsed?.note).assertEqual('dir=/data')
      const bare = parseInboxEntry('{"kind":"stop","name":"x","at":5}')
      expect(bare?.note).assertEqual('')
    })
    it('损坏或字段不合法的内容解析为 undefined', 0, () => {
      expect(parseInboxEntry('not json') === undefined).assertTrue()
      expect(parseInboxEntry('{"kind":"boom","name":"x","at":1}') === undefined).assertTrue()
      expect(parseInboxEntry('{"kind":"start","name":1,"at":1}') === undefined).assertTrue()
      expect(parseInboxEntry('{"kind":"start","name":"x","at":"1"}') === undefined).assertTrue()
      expect(parseInboxEntry('{"kind":"start","name":"x"}') === undefined).assertTrue()
    })
    it('文件名按时间戳排序,nonce 里的非法字符被去掉并限长', 0, () => {
      const early = inboxFileName(entry('start', 'a', 99), 'a/b-c')
      const late = inboxFileName(entry('stop', 'a', 1000), 'zz')
      expect(early).assertEqual('0000000000099_start_abc.json')
      expect(early < late).assertTrue()
      expect(inboxFileName(entry('authOn', '', 1), '../..')).assertEqual('0000000000001_authOn_x.json')
      expect(inboxFileName(entry('start', 'a', 1), '0123456789abcdefXYZ')).assertEqual('0000000000001_start_0123456789ab.json')
    })
  })

  describe('parseStrategyName', () => {
    it('识别 fg_t_ / fg_g_ / fg_u_ 加会话 ID', 0, () => {
      expect(parseStrategyName('fg_t_abc123')?.tag).assertEqual('time')
      expect(parseStrategyName('fg_g_abc123')?.tag).assertEqual('goal')
      expect(parseStrategyName('fg_u_abc123')?.tag).assertEqual('usage')
      expect(parseStrategyName('fg_t_abc123')?.idPart).assertEqual('abc123')
      expect(parseStrategyName(timeStrategyName(SESSION_ID))?.idPart).assertEqual('ab12cd34ef56')
      expect(parseStrategyName(goalStrategyName(SESSION_ID))?.tag).assertEqual('goal')
      expect(parseStrategyName(usageStrategyName(SESSION_ID))?.tag).assertEqual('usage')
    })
    it('不是本应用会话策略的名字返回 undefined', 0, () => {
      expect(parseStrategyName('lab_se_1') === undefined).assertTrue()
      expect(parseStrategyName('fg_') === undefined).assertTrue()
      expect(parseStrategyName('fg_t_') === undefined).assertTrue()
      expect(parseStrategyName('fg_x_abc') === undefined).assertTrue()
      expect(parseStrategyName('fg_t_a-b') === undefined).assertTrue()
      expect(parseStrategyName('fg_tt_abc') === undefined).assertTrue()
      expect(parseStrategyName('') === undefined).assertTrue()
    })
  })

  describe('noticeActionOf', () => {
    it('时间与按使用量会话提醒"时间到",目标会话提醒"确认进度",其他不提醒', 0, () => {
      expect(noticeActionOf(timeStrategyName(SESSION_ID))).assertEqual('blocked')
      expect(noticeActionOf(usageStrategyName(SESSION_ID))).assertEqual('blocked')
      expect(noticeActionOf(goalStrategyName(SESSION_ID))).assertEqual('checkIn')
      expect(noticeActionOf('lab_se_1') === undefined).assertTrue()
      expect(noticeActionOf('') === undefined).assertTrue()
    })
  })

  describe('inboxToEvents', () => {
    it('时间会话的 start 转成回调时刻的 usageDue,延迟处理按截止时刻结算', 0, () => {
      const state = timeState()
      const rule = state.rules[0]
      const result = inboxToEvents(state, [entry('start', timeStrategyName(SESSION_ID), 20 * MIN)])
      expect(result.ruleEvents.length).assertEqual(1)
      expect(result.ruleEvents[0].ruleId).assertEqual('r1')
      expect(result.ruleEvents[0].events.length).assertEqual(1)
      expect(result.ruleEvents[0].events[0].type).assertEqual('usageDue')
      expect(result.ruleEvents[0].events[0].at).assertEqual(20 * MIN)

      const stepped = step(state.runtime['r1'], rule, result.ruleEvents[0].events[0], CTX)
      let ended = false
      for (const effect of stepped.effects) {
        if (effect.type === 'sessionEnded') {
          ended = true
          expect(effect.session?.endedAt).assertEqual(15 * MIN)
        }
      }
      expect(ended).assertTrue()
      expect(stepped.runtime.lockedUntil).assertEqual(45 * MIN)
      expect(phaseOf(stepped.runtime, 20 * MIN)).assertEqual('blocked')
    })

    it('按使用量会话的 start 同样匹配', 0, () => {
      const result = inboxToEvents(timeState(), [entry('start', usageStrategyName(SESSION_ID), 8 * MIN)])
      expect(result.ruleEvents.length).assertEqual(1)
      expect(result.ruleEvents[0].events[0].at).assertEqual(8 * MIN)
    })

    it('目标会话的 start 触发询问,阶段为 checkIn', 0, () => {
      const rule = makeRule('goal')
      const rt = step(
        { ruleId: 'r1' }, rule,
        { type: 'startGoal', at: 0, sessionId: SESSION_ID, goalText: '写完周报初稿', intervalMin: 10 }, CTX,
      ).runtime
      const state = makeState(rule, rt)
      const result = inboxToEvents(state, [entry('start', goalStrategyName(SESSION_ID), 10 * MIN)])
      expect(result.ruleEvents.length).assertEqual(1)
      const next = step(rt, rule, result.ruleEvents[0].events[0], CTX).runtime
      expect(phaseOf(next, 10 * MIN)).assertEqual('checkIn')
      // 已经在等待回答时,重复的回调不再产生事件
      state.runtime['r1'] = next
      const again = inboxToEvents(state, [entry('start', goalStrategyName(SESSION_ID), 11 * MIN)])
      expect(again.ruleEvents.length).assertEqual(0)
      expect(again.ignored).assertEqual(1)
    })

    it('幂等:会话结算后再处理同一批事件不产生新事件', 0, () => {
      const state = timeState()
      const batch = [entry('start', timeStrategyName(SESSION_ID), 20 * MIN)]
      const first = inboxToEvents(state, batch)
      state.runtime['r1'] = step(state.runtime['r1'], state.rules[0], first.ruleEvents[0].events[0], CTX).runtime
      const second = inboxToEvents(state, batch)
      expect(second.ruleEvents.length).assertEqual(0)
      expect(second.ignored).assertEqual(1)
    })

    it('同一批里同名的重复回调只产生一次事件,并按回调时间排序处理', 0, () => {
      const name = timeStrategyName(SESSION_ID)
      const result = inboxToEvents(timeState(), [
        entry('start', name, 30 * MIN),
        entry('start', name, 20 * MIN),
      ])
      expect(result.ruleEvents.length).assertEqual(1)
      expect(result.ruleEvents[0].events[0].at).assertEqual(20 * MIN)
      expect(result.ignored).assertEqual(1)
    })

    it('stop、实验策略、别的会话、已停用或没有进行中会话的规则都被忽略', 0, () => {
      const state = timeState()
      const result = inboxToEvents(state, [
        entry('stop', timeStrategyName(SESSION_ID), 20 * MIN),
        entry('start', 'lab_se_1', 20 * MIN),
        entry('start', 'fg_t_someoneelse', 20 * MIN),
      ])
      expect(result.ruleEvents.length).assertEqual(0)
      expect(result.ignored).assertEqual(3)
      state.rules[0].enabled = false
      expect(inboxToEvents(state, [entry('start', timeStrategyName(SESSION_ID), 20 * MIN)]).ruleEvents.length).assertEqual(0)
      const idle = makeState(makeRule('ask'), undefined)
      expect(inboxToEvents(idle, [entry('start', timeStrategyName(SESSION_ID), 20 * MIN)]).ruleEvents.length).assertEqual(0)
    })

    it('授权开关回调只标记 authChanged', 0, () => {
      const state = timeState()
      const on = inboxToEvents(state, [entry('authOn', '', 1)])
      expect(on.authChanged).assertTrue()
      expect(on.ruleEvents.length).assertEqual(0)
      expect(inboxToEvents(state, [entry('authOff', '', 1)]).authChanged).assertTrue()
      expect(inboxToEvents(state, []).authChanged).assertFalse()
    })

    it('不修改传入的状态和事件数组', 0, () => {
      const state = timeState()
      const before = JSON.stringify(state)
      const entries = [entry('start', timeStrategyName(SESSION_ID), 20 * MIN), entry('start', 'x', 1)]
      inboxToEvents(state, entries)
      expect(JSON.stringify(state)).assertEqual(before)
      expect(entries[0].at).assertEqual(20 * MIN)
      expect(entries[1].name).assertEqual('x')
    })
  })
}
