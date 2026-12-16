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
} from '../../Index'

// 扩展写下的 inbox 事件:文件格式、策略名解析,以及转成状态机事件时的幂等与时间戳语义

const CTX: FsmContext = { deviceId: 'dev-test', tzOffsetMin: 0 }
const SESSION_ID = 'ab12-cd34-ef56'
const MIN = 60000

function makeRule(): GuardRule {
  const rule = createDefaultRule('r1', 'dev-test', 0, '短视频')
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

function goalState(): AppState {
  const rule = makeRule()
  const rt = step(
    { ruleId: 'r1' }, rule,
    { type: 'startGoal', at: 0, sessionId: SESSION_ID, goalText: '写完周报初稿', intervalMin: 15 }, CTX,
  ).runtime
  return makeState(rule, rt)
}

export default function guardInboxTest(): void {
  describe('inbox 文件格式', () => {
    it('序列化后可原样解析,note 缺省为空串', 0, () => {
      const original = entry('start', 'fg_g_abc', 1234)
      original.note = 'dir=/data'
      const parsed = parseInboxEntry(serializeInboxEntry(original))
      expect(parsed === undefined).assertFalse()
      expect(parsed?.kind).assertEqual('start')
      expect(parsed?.name).assertEqual('fg_g_abc')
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
    it('识别 fg_g_ 加会话 ID', 0, () => {
      expect(parseStrategyName('fg_g_abc123')?.tag).assertEqual('goal')
      expect(parseStrategyName('fg_g_abc123')?.idPart).assertEqual('abc123')
      expect(parseStrategyName(goalStrategyName(SESSION_ID))?.idPart).assertEqual('ab12cd34ef56')
    })
    it('不是本应用会话策略的名字(含旧版本的 fg_t_ / fg_u_)返回 undefined', 0, () => {
      expect(parseStrategyName('lab_se_1') === undefined).assertTrue()
      expect(parseStrategyName('fg_') === undefined).assertTrue()
      expect(parseStrategyName('fg_g_') === undefined).assertTrue()
      expect(parseStrategyName('fg_t_abc123') === undefined).assertTrue()
      expect(parseStrategyName('fg_u_abc123') === undefined).assertTrue()
      expect(parseStrategyName('fg_x_abc') === undefined).assertTrue()
      expect(parseStrategyName('fg_g_a-b') === undefined).assertTrue()
      expect(parseStrategyName('fg_gg_abc') === undefined).assertTrue()
      expect(parseStrategyName('') === undefined).assertTrue()
    })
  })

  describe('noticeActionOf', () => {
    it('目标会话提醒"确认进度",其他不提醒', 0, () => {
      expect(noticeActionOf(goalStrategyName(SESSION_ID))).assertEqual('checkIn')
      expect(noticeActionOf('fg_t_abc123') === undefined).assertTrue()
      expect(noticeActionOf('lab_se_1') === undefined).assertTrue()
      expect(noticeActionOf('') === undefined).assertTrue()
    })
  })

  describe('inboxToEvents', () => {
    it('目标会话的 start 转成回调时刻的 usageDue,阶段为 checkIn', 0, () => {
      const state = goalState()
      const rule = state.rules[0]
      const result = inboxToEvents(state, [entry('start', goalStrategyName(SESSION_ID), 20 * MIN)])
      expect(result.ruleEvents.length).assertEqual(1)
      expect(result.ruleEvents[0].ruleId).assertEqual('r1')
      expect(result.ruleEvents[0].events.length).assertEqual(1)
      expect(result.ruleEvents[0].events[0].type).assertEqual('usageDue')
      expect(result.ruleEvents[0].events[0].at).assertEqual(20 * MIN)

      const stepped = step(state.runtime['r1'], rule, result.ruleEvents[0].events[0], CTX)
      let prompted = false
      for (const effect of stepped.effects) {
        if (effect.type === 'promptCheckIn') prompted = true
      }
      expect(prompted).assertTrue()
      expect(phaseOf(stepped.runtime)).assertEqual('checkIn')
      // 已经在等待回答时,重复的回调不再产生事件
      state.runtime['r1'] = stepped.runtime
      const again = inboxToEvents(state, [entry('start', goalStrategyName(SESSION_ID), 21 * MIN)])
      expect(again.ruleEvents.length).assertEqual(0)
      expect(again.ignored).assertEqual(1)
    })

    it('回调早于询问时刻也送 usageDue,托管平台按系统触发的那一刻进入询问', 0, () => {
      const state = goalState()
      const rule = state.rules[0]
      const result = inboxToEvents(state, [entry('start', goalStrategyName(SESSION_ID), 10 * MIN)])
      const stepped = step(state.runtime['r1'], rule, result.ruleEvents[0].events[0], CTX)
      expect(phaseOf(stepped.runtime)).assertEqual('checkIn')
      expect(stepped.runtime.session?.awaitingAnswerSince).assertEqual(10 * MIN)
    })

    it('幂等:进入询问后再处理同一批事件不产生新事件', 0, () => {
      const state = goalState()
      const batch = [entry('start', goalStrategyName(SESSION_ID), 20 * MIN)]
      const first = inboxToEvents(state, batch)
      state.runtime['r1'] = step(state.runtime['r1'], state.rules[0], first.ruleEvents[0].events[0], CTX).runtime
      const second = inboxToEvents(state, batch)
      expect(second.ruleEvents.length).assertEqual(0)
      expect(second.ignored).assertEqual(1)
    })

    it('同一批里同名的重复回调只产生一次事件,并按回调时间排序处理', 0, () => {
      const name = goalStrategyName(SESSION_ID)
      const result = inboxToEvents(goalState(), [
        entry('start', name, 30 * MIN),
        entry('start', name, 20 * MIN),
      ])
      expect(result.ruleEvents.length).assertEqual(1)
      expect(result.ruleEvents[0].events[0].at).assertEqual(20 * MIN)
      expect(result.ignored).assertEqual(1)
    })

    it('stop、实验策略、旧版本策略、别的会话、已停用或没有进行中会话的规则都被忽略', 0, () => {
      const state = goalState()
      const result = inboxToEvents(state, [
        entry('stop', goalStrategyName(SESSION_ID), 20 * MIN),
        entry('start', 'lab_se_1', 20 * MIN),
        entry('start', 'fg_t_ab12cd34ef56', 20 * MIN),
        entry('start', 'fg_g_someoneelse', 20 * MIN),
      ])
      expect(result.ruleEvents.length).assertEqual(0)
      expect(result.ignored).assertEqual(4)
      state.rules[0].enabled = false
      expect(inboxToEvents(state, [entry('start', goalStrategyName(SESSION_ID), 20 * MIN)]).ruleEvents.length).assertEqual(0)
      const idle = makeState(makeRule(), undefined)
      expect(inboxToEvents(idle, [entry('start', goalStrategyName(SESSION_ID), 20 * MIN)]).ruleEvents.length).assertEqual(0)
    })

    it('授权开关回调只标记 authChanged', 0, () => {
      const state = goalState()
      const on = inboxToEvents(state, [entry('authOn', '', 1)])
      expect(on.authChanged).assertTrue()
      expect(on.ruleEvents.length).assertEqual(0)
      expect(inboxToEvents(state, [entry('authOff', '', 1)]).authChanged).assertTrue()
      expect(inboxToEvents(state, []).authChanged).assertFalse()
    })

    it('不修改传入的状态和事件数组', 0, () => {
      const state = goalState()
      const before = JSON.stringify(state)
      const entries = [entry('start', goalStrategyName(SESSION_ID), 20 * MIN), entry('start', 'x', 1)]
      inboxToEvents(state, entries)
      expect(JSON.stringify(state)).assertEqual(before)
      expect(entries[0].at).assertEqual(20 * MIN)
      expect(entries[1].name).assertEqual('x')
    })
  })
}
