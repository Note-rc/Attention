import { describe, it, expect } from '@ohos/hypium'
import {
  ExportPayload,
  GuardRule,
  Session,
  allowedCheckInOptions,
  createDefaultRule,
  createDefaultSettings,
  goalLength,
  isValidImportPayload,
  localDayKey,
  stripDeviceLocalTargets,
} from '../../Index'

// 导出过滤、导入校验与 FSM 辅助函数

function sampleRule(): GuardRule {
  const rule = createDefaultRule('r1', 'dev-a', 100, '短视频')
  rule.targets = [
    { kind: 'web', value: 'youtube.com', addedAt: 0 },
    { kind: 'android', value: 'com.example.video', addedAt: 0 },
    { kind: 'ios', value: 'opaque-ios', addedAt: 0 },
    { kind: 'harmony', value: 'opaque-hm', addedAt: 0 },
  ]
  return rule
}

function sampleSession(): Session {
  return {
    id: 's1',
    ruleId: 'r1',
    mode: 'time',
    startedAt: 0,
    checkIns: [],
    status: 'ended',
    deviceId: 'dev-a',
    schemaVersion: 1,
    updatedAt: 0,
    deleted: false,
  }
}

function payload(rules: GuardRule[], sessions: Session[], version: number = 1): ExportPayload {
  return { version, rules, sessions }
}

export default function validateTest(): void {
  describe('导出过滤', () => {
    it('去掉 ios / harmony 目标且不修改原规则', 0, () => {
      const rule = sampleRule()
      const stripped = stripDeviceLocalTargets([rule])
      const kinds: string[] = []
      for (const tg of stripped[0].targets) kinds.push(tg.kind)
      expect(kinds.join(',')).assertEqual('web,android')
      expect(rule.targets.length).assertEqual(4)
    })
  })

  describe('导入校验', () => {
    it('合法载荷通过', 0, () => {
      expect(isValidImportPayload(payload([sampleRule()], [sampleSession()]))).assertTrue()
    })

    it('未知版本被拒绝', 0, () => {
      expect(isValidImportPayload(payload([sampleRule()], [], 2))).assertFalse()
    })

    it('数值越界被拒绝', 0, () => {
      const cases: Array<(r: GuardRule) => void> = [
        (r: GuardRule) => { r.lockoutMin = -1 },
        (r: GuardRule) => { r.lockoutMin = 1441 },
        (r: GuardRule) => { r.defaultDurationMin = 0 },
        (r: GuardRule) => { r.checkInIntervalMin = 121 },
        (r: GuardRule) => { r.graceLeaveSec = 3601 },
        (r: GuardRule) => { r.maxNotDoneCount = 0 },
        (r: GuardRule) => { r.durationOptionsMin = [] },
        (r: GuardRule) => { r.durationOptionsMin = [5, 1.5] },
      ]
      for (const mutate of cases) {
        const rule = sampleRule()
        mutate(rule)
        expect(isValidImportPayload(payload([rule], []))).assertFalse()
      }
    })

    it('规则名与 id 校验:墓碑允许空名,未删除规则不允许', 0, () => {
      const live = sampleRule()
      live.name = '   '
      expect(isValidImportPayload(payload([live], []))).assertFalse()

      const tomb = sampleRule()
      tomb.name = ''
      tomb.deleted = true
      expect(isValidImportPayload(payload([tomb], []))).assertTrue()

      const blankId = sampleRule()
      blankId.id = ' '
      expect(isValidImportPayload(payload([blankId], []))).assertFalse()
    })

    it('目标值与会话 id 不能为空', 0, () => {
      const rule = sampleRule()
      rule.targets = [{ kind: 'web', value: ' ', addedAt: 0 }]
      expect(isValidImportPayload(payload([rule], []))).assertFalse()

      const session = sampleSession()
      session.ruleId = ''
      expect(isValidImportPayload(payload([sampleRule()], [session]))).assertFalse()
    })
  })

  describe('FSM 辅助函数', () => {
    it('goalLength 按码点计数并忽略首尾空白', 0, () => {
      expect(goalLength('  写周报 ')).assertEqual(3)
      expect(goalLength('ab😀')).assertEqual(3)
      expect(goalLength('   ')).assertEqual(0)
    })

    it('allowedCheckInOptions 为不大于上限的档位加上上限本身', 0, () => {
      const rule = sampleRule()
      rule.checkInIntervalMin = 12
      expect(allowedCheckInOptions(rule).join(',')).assertEqual('5,10,12')
      rule.checkInIntervalMin = 30
      expect(allowedCheckInOptions(rule).join(',')).assertEqual('5,10,15,30')
    })

    it('localDayKey 按设备时区取日期', 0, () => {
      const at = Date.UTC(2026, 10, 29, 20, 0, 0)
      expect(localDayKey(at, 0)).assertEqual('2026-11-29')
      expect(localDayKey(at, 480)).assertEqual('2026-11-30')
    })

    it('默认设置与默认规则带有同步元数据', 0, () => {
      const settings = createDefaultSettings('dev-a', 5)
      expect(settings.notificationsEnabled).assertTrue()
      expect(settings.updatedAt).assertEqual(5)
      const rule = createDefaultRule('r9', 'dev-a', 7)
      expect(rule.deleted).assertFalse()
      expect(rule.schemaVersion).assertEqual(1)
    })
  })
}
