import { describe, it, expect } from '@ohos/hypium'
import {
  GuardRule,
  ValidateResult,
  createDefaultRule,
  findTargetOwner,
  validateRuleDraft,
} from '../../Index'

// 规则草稿校验:名称、数值范围、鸿蒙目标的重复与跨规则冲突、规范化

function makeRule(id: string, name: string, tokens: string[]): GuardRule {
  const rule = createDefaultRule(id, 'dev-test', 0, name)
  rule.targets = tokens.map((tk) => ({ kind: 'harmony', value: tk, addedAt: 0 }))
  return rule
}

function errorOf(result: ValidateResult): string {
  return result.ok ? 'ok' : (result.error ?? 'missing')
}

export default function ruleDraftTest(): void {
  describe('validateRuleDraft 基本字段', () => {
    it('默认规则通过,返回新对象且不改入参', 0, () => {
      const draft = makeRule('r1', '短视频', ['tok-a'])
      const result = validateRuleDraft(draft, [draft])
      expect(result.ok).assertTrue()
      expect(result.rule !== undefined && result.rule !== draft).assertTrue()
      expect(result.rule?.name).assertEqual('短视频')
      expect(draft.checkInIntervalMin).assertEqual(15)
    })

    it('名称去空白;为空或全是空白报 name_empty', 0, () => {
      const trimmed = makeRule('r1', '  短视频  ', [])
      expect(validateRuleDraft(trimmed, []).rule?.name).assertEqual('短视频')
      expect(errorOf(validateRuleDraft(makeRule('r1', '', []), []))).assertEqual('name_empty')
      expect(errorOf(validateRuleDraft(makeRule('r1', '   ', []), []))).assertEqual('name_empty')
    })

    it('名称最多 30 个字符,按码点计数', 0, () => {
      let ok = ''
      for (let i = 0; i < 30; i++) ok += '一'
      expect(validateRuleDraft(makeRule('r1', ok, []), []).ok).assertTrue()
      expect(errorOf(validateRuleDraft(makeRule('r1', ok + '一', []), []))).assertEqual('name_too_long')
      let emoji = ''
      for (let i = 0; i < 30; i++) emoji += '😀'
      expect(validateRuleDraft(makeRule('r1', emoji, []), []).ok).assertTrue()
      expect(errorOf(validateRuleDraft(makeRule('r1', emoji + '😀', []), []))).assertEqual('name_too_long')
    })

    it('询问间隔 1..120、离开宽限 0..3600、连续未完成 1..20', 0, () => {
      const draft = makeRule('r1', 'a', [])
      draft.checkInIntervalMin = 0
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('interval_invalid')
      draft.checkInIntervalMin = 121
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('interval_invalid')
      draft.checkInIntervalMin = 120
      draft.graceLeaveSec = -1
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('grace_invalid')
      draft.graceLeaveSec = 3601
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('grace_invalid')
      draft.graceLeaveSec = 3600
      draft.maxNotDoneCount = 0
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('max_not_done_invalid')
      draft.maxNotDoneCount = 21
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('max_not_done_invalid')
      draft.maxNotDoneCount = 20
      expect(validateRuleDraft(draft, []).ok).assertTrue()
    })
  })

  describe('validateRuleDraft 目标', () => {
    it('同一规则里重复的鸿蒙 token 报 target_duplicate 并带上 token', 0, () => {
      const draft = makeRule('r1', 'a', ['tok-a', 'tok-b', 'tok-a'])
      const result = validateRuleDraft(draft, [])
      expect(errorOf(result)).assertEqual('target_duplicate')
      expect(result.detail).assertEqual('tok-a')
    })

    it('被其他规则占用的 token 报 target_conflict 并带上规则名', 0, () => {
      const other = makeRule('r2', '工作软件', ['tok-a'])
      const result = validateRuleDraft(makeRule('r1', 'a', ['tok-a']), [other])
      expect(errorOf(result)).assertEqual('target_conflict')
      expect(result.detail).assertEqual('工作软件')
    })

    it('编辑自己或占用者已删除时不冲突', 0, () => {
      const self = makeRule('r1', 'a', ['tok-a'])
      expect(validateRuleDraft(self, [self]).ok).assertTrue()
      const gone = makeRule('r2', '旧规则', ['tok-a'])
      gone.deleted = true
      expect(validateRuleDraft(makeRule('r1', 'a', ['tok-a']), [gone]).ok).assertTrue()
    })

    it('非鸿蒙目标原样保留,不参与重复与冲突检查', 0, () => {
      const draft = makeRule('r1', 'a', ['tok-a'])
      draft.targets.push({ kind: 'web', value: 'example.com', addedAt: 1 })
      draft.targets.push({ kind: 'web', value: 'example.com', addedAt: 2 })
      const other = makeRule('r2', 'b', [])
      other.targets = [{ kind: 'web', value: 'example.com', addedAt: 0 }]
      const result = validateRuleDraft(draft, [other])
      expect(result.ok).assertTrue()
      expect(result.rule?.targets.length).assertEqual(3)
    })

    it('findTargetOwner 按类型与值匹配,可排除规则', 0, () => {
      const a = makeRule('r1', 'a', ['tok-a'])
      const b = makeRule('r2', 'b', ['tok-b'])
      expect(findTargetOwner([a, b], { kind: 'harmony', value: 'tok-b', addedAt: 0 })?.id).assertEqual('r2')
      expect(findTargetOwner([a, b], { kind: 'harmony', value: 'tok-b', addedAt: 0 }, 'r2') === undefined).assertTrue()
      expect(findTargetOwner([a, b], { kind: 'android', value: 'tok-b', addedAt: 0 }) === undefined).assertTrue()
    })
  })
}
