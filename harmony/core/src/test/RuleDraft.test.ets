import { describe, it, expect } from '@ohos/hypium'
import {
  DurationPlan,
  GuardRule,
  ValidateResult,
  createDefaultRule,
  findTargetOwner,
  maxDurationChoices,
  maxDurationOf,
  optionsForMax,
  validateRuleDraft,
} from '../../Index'

// 规则草稿校验:名称、档位、数值范围、鸿蒙目标的重复与跨规则冲突、规范化;以及编辑页「每次最长」到档位的推导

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
      expect(draft.durationOptionsMin.join(',')).assertEqual('5,10,15,30')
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

    it('时长档位:去重升序,空或越界报错', 0, () => {
      const draft = makeRule('r1', 'a', [])
      draft.durationOptionsMin = [30, 5, 15, 5, 10]
      expect(validateRuleDraft(draft, []).rule?.durationOptionsMin.join(',')).assertEqual('5,10,15,30')
      draft.durationOptionsMin = []
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('duration_options_invalid')
      draft.durationOptionsMin = [0, 5]
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('duration_options_invalid')
      draft.durationOptionsMin = [5, 1441]
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('duration_options_invalid')
      draft.durationOptionsMin = [1, 1440]
      expect(validateRuleDraft(draft, []).ok).assertTrue()
      draft.durationOptionsMin = [1.5]
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('duration_options_invalid')
    })

    it('默认时长不在档位内时取不超过它的最大档位,没有则取最小档位', 0, () => {
      const draft = makeRule('r1', 'a', [])
      draft.durationOptionsMin = [5, 10, 30]
      draft.defaultDurationMin = 20
      expect(validateRuleDraft(draft, []).rule?.defaultDurationMin).assertEqual(10)
      draft.defaultDurationMin = 3
      expect(validateRuleDraft(draft, []).rule?.defaultDurationMin).assertEqual(5)
      draft.defaultDurationMin = 30
      expect(validateRuleDraft(draft, []).rule?.defaultDurationMin).assertEqual(30)
    })

    it('冷静期 0..1440', 0, () => {
      const draft = makeRule('r1', 'a', [])
      draft.lockoutMin = 0
      expect(validateRuleDraft(draft, []).ok).assertTrue()
      draft.lockoutMin = 1440
      expect(validateRuleDraft(draft, []).ok).assertTrue()
      draft.lockoutMin = -1
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('lockout_invalid')
      draft.lockoutMin = 1441
      expect(errorOf(validateRuleDraft(draft, []))).assertEqual('lockout_invalid')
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

  describe('每次最长与档位推导', () => {
    it('默认规则的上限是 30 分钟,且与默认档位一致', 0, () => {
      const rule = createDefaultRule('r1', 'dev-test', 0, 'a')
      expect(maxDurationOf(rule.durationOptionsMin)).assertEqual(30)
      const plan: DurationPlan = optionsForMax(30, rule.defaultDurationMin)
      expect(plan.options.join(',')).assertEqual(rule.durationOptionsMin.join(','))
      expect(plan.defaultMin).assertEqual(rule.defaultDurationMin)
    })

    it('档位取阶梯里不超过上限的部分', 0, () => {
      expect(optionsForMax(5, 15).options.join(',')).assertEqual('5')
      expect(optionsForMax(10, 15).options.join(',')).assertEqual('5,10')
      expect(optionsForMax(15, 15).options.join(',')).assertEqual('5,10,15')
      expect(optionsForMax(60, 15).options.join(',')).assertEqual('5,10,15,30,60')
    })

    it('上限不在阶梯里时补上它', 0, () => {
      expect(optionsForMax(45, 15).options.join(',')).assertEqual('5,10,15,30,45')
      expect(optionsForMax(1, 15).options.join(',')).assertEqual('1')
      expect(optionsForMax(120, 15).options.join(',')).assertEqual('5,10,15,30,60,120')
    })

    it('默认时长尽量保留,否则落到不超过它的最大一档', 0, () => {
      expect(optionsForMax(60, 15).defaultMin).assertEqual(15)
      expect(optionsForMax(10, 15).defaultMin).assertEqual(10)
      expect(optionsForMax(5, 30).defaultMin).assertEqual(5)
      expect(optionsForMax(1, 0).defaultMin).assertEqual(1)
      expect(optionsForMax(30, 20).defaultMin).assertEqual(15)
    })

    it('默认时长一定在档位里,推导结果能通过规则校验', 0, () => {
      const maxes: number[] = [1, 5, 7, 10, 15, 30, 45, 60, 90, 240]
      const defaults: number[] = [0, 1, 5, 12, 15, 20, 30, 100]
      for (const max of maxes) {
        for (const def of defaults) {
          const plan: DurationPlan = optionsForMax(max, def)
          expect(plan.options.indexOf(plan.defaultMin) >= 0).assertTrue()
          expect(plan.options[plan.options.length - 1]).assertEqual(max)
          const draft = makeRule('r1', 'a', [])
          draft.durationOptionsMin = plan.options
          draft.defaultDurationMin = plan.defaultMin
          const result = validateRuleDraft(draft, [])
          expect(result.ok).assertTrue()
          expect(result.rule?.defaultDurationMin).assertEqual(plan.defaultMin)
        }
      }
    })

    it('候选包含阶梯和已有的自定义上限;档位为空按阶梯最大一档处理', 0, () => {
      expect(maxDurationChoices([5, 10, 15, 30]).join(',')).assertEqual('5,10,15,30,60')
      expect(maxDurationChoices([5, 45]).join(',')).assertEqual('5,10,15,30,45,60')
      expect(maxDurationChoices([1]).join(',')).assertEqual('1,5,10,15,30,60')
      expect(maxDurationChoices([5, 120]).join(',')).assertEqual('5,10,15,30,60,120')
      expect(maxDurationOf([])).assertEqual(60)
      expect(maxDurationChoices([]).join(',')).assertEqual('5,10,15,30,60')
    })
  })
}
