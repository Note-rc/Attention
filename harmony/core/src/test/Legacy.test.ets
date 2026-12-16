import { describe, it, expect } from '@ohos/hypium'
import {
  AppState, GuardRule, Session, createDefaultRule, createDefaultSettings, dropLegacyData, isLegacySession, step,
} from '../../Index'
import { asRecord, buildSession, parseJson } from './VectorHarness'

// 旧版本的限定时长数据:读取时直接丢弃,不做迁移。

function legacyTimeSession(id: string): Session {
  return buildSession(parseJson(
    `{"id":"${id}","ruleId":"r1","mode":"time","startedAt":0,"status":"expired","deadlineAt":900000}`), undefined)
}

function goalSession(): Session {
  const rule = createDefaultRule('r1', 'phone', 0)
  rule.targets = [{ kind: 'harmony', value: 'tok', addedAt: 0 }]
  const runtime = step({ ruleId: 'r1' }, rule, {
    type: 'startGoal', at: 1000, sessionId: 'goal-1', goalText: '写完周报初稿', intervalMin: 10,
  }, { deviceId: 'phone', tzOffsetMin: 0 }).runtime
  const session = runtime.session
  if (session === undefined) throw new Error('no session')
  return session
}

export default function legacyTest(): void {
  describe('旧版本数据清理', () => {
    it('限定时长会话和缺少目标信息的会话视为旧数据', 0, () => {
      expect(isLegacySession(legacyTimeSession('t1'))).assertTrue()
      expect(isLegacySession(goalSession())).assertFalse()
      const noGoal = buildSession(parseJson('{"id":"x","ruleId":"r1","status":"ended"}'), undefined)
      expect(isLegacySession(noGoal)).assertTrue()
    })

    it('丢弃历史和运行态里的旧会话,规则只保留现行字段', 0, () => {
      const rule = createDefaultRule('r1', 'phone', 0, '短视频')
      rule.targets = [{ kind: 'harmony', value: 'tok', addedAt: 0 }]
      const legacyRule = asRecord(parseJson(JSON.stringify(rule)))
      legacyRule['mode'] = 'time'
      legacyRule['lockoutMin'] = 30
      legacyRule['durationOptionsMin'] = parseJson('[5,10]')
      const good = goalSession()
      const state: AppState = {
        rules: [legacyRule as Object as GuardRule],
        runtime: {
          'r1': { ruleId: 'r1', session: legacyTimeSession('t-active') },
        },
        sessions: [legacyTimeSession('t1'), good],
        settings: createDefaultSettings('phone', 0),
        deviceId: 'phone',
      }
      dropLegacyData(state)
      expect(state.sessions.length).assertEqual(1)
      expect(state.sessions[0].id).assertEqual('goal-1')
      expect(state.runtime['r1'] === undefined).assertTrue()
      const saved = asRecord(parseJson(JSON.stringify(state.rules[0])))
      expect(Object.keys(saved).indexOf('mode')).assertEqual(-1)
      expect(Object.keys(saved).indexOf('lockoutMin')).assertEqual(-1)
      expect(Object.keys(saved).indexOf('durationOptionsMin')).assertEqual(-1)
      expect(state.rules[0].name).assertEqual('短视频')
      expect(state.rules[0].targets.length).assertEqual(1)
    })

    it('保留进行中的目标会话', 0, () => {
      const rule = createDefaultRule('r1', 'phone', 0)
      const session = goalSession()
      const state: AppState = {
        rules: [rule],
        runtime: { 'r1': { ruleId: 'r1', session: session } },
        sessions: [],
        settings: createDefaultSettings('phone', 0),
        deviceId: 'phone',
      }
      dropLegacyData(state)
      expect(state.runtime['r1'].session?.id).assertEqual('goal-1')
      expect(state.runtime['r1'].session?.goalText).assertEqual('写完周报初稿')
    })
  })
}
