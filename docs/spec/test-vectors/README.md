# 测试向量

各端的实现用这里的 JSON 做一致性测试。每个文件自带 `baseRule` 等基础数据,不依赖实现里的默认值。

## 文件

- `fsm.json`:会话状态机(`step` 与 `nextWakeAt`)
- `rule-change.json`:规则修改、到期应用、设置修改
- `web-target.json`:网站目标的规范化、匹配、优先级解析、重复检测
- `merge.json`:规则、会话、设置的合并

## 通用约定

- 时间一律是毫秒,为了可读性用较小的数字(从 0 开始),`60000` 表示 1 分钟。
- **简写目标**:目标可以写成字符串 `kind:value`,web 目标可带路径前缀 `web:youtube.com/shorts`(第一个 `/` 之后是路径前缀,补回开头的 `/`)。展开为 `{ kind, value, pathPrefix?, addedAt: 0 }`。
- **规则**:`baseRule` 加上用例里的 `rule`(或 `current`、`draft`、`local`、`remote` 等)覆盖得到完整规则。覆盖里的 `targets` 可使用简写。
- **期望里的目标**:`expect` 里的 `targets`(包括 `pendingChange.patch.targets`)同样先展开简写再比较。
- **会话**:用例里的会话对象缺少的同步元数据按 `deviceId = "dev-a"`、`schemaVersion = 1`、`deleted = false`、`updatedAt = 0` 补齐,缺少 `checkIns` 补空数组,缺少 `startedAt` 补 0。

## 期望值的匹配语义

- **子集匹配**:期望对象里的每个键都要在实际对象里存在且相等,实际对象可以有多余的键。数组要求长度相同,逐个元素做子集匹配。
- **`null` 表示不存在**:期望值为 `null` 时,实际对象里该键必须不存在(或为空值)。
- `effects` 要求顺序和个数完全一致,每个元素做子集匹配。

## fsm.json

```
{ ctx, baseRule, cases: [ { name, rule?, ctx?, steps: [ { event, expect: { effects, runtime? } } ] } ], wakeCases: [ ... ] }
```

每个用例从 `{ ruleId: "r1" }` 的空运行态开始,依次送入 `steps` 里的事件,每步比较效果和运行态。被拒绝的事件(`rejected`)运行态保持不变。

`wakeCases`:给定规则和运行态,`nextWakeAt` 应等于 `expect`(`null` 表示没有唤醒)。

## rule-change.json

- `cases`:`planRuleEdit`。`current` 为 `null` 表示新建规则。`ctx.cooldownMin` 给冷静期。比较 `expect.rule`。
- `dueCases`:`applyDuePending`。
- `viewCases`:`effectiveView`。
- `settingsCases`:`planSettingsEdit`;`settingsDueCases`:`applyDueSettings`。

## web-target.json

- `normalizeCases`:输入 → `{ ok: true, host, pathPrefix? }` 或 `{ ok: false, reason }`
- `matchCases`:目标简写 + URL → 是否匹配
- `resolveCases`:给定规则列表和 URL → 应归属的规则 ID(无则 `null`),已禁用和已删除的规则不参与
- `duplicateCases`:给定规则列表、候选目标、可选的 `excludeRuleId` → 占用者规则 ID(无则 `null`)

## merge.json

- `ruleCases`:`mergeRules`,比较结果规则列表(按顺序)里每条规则的子集
- `sessionCases`:`mergeSessions`,比较结果的 `id` 顺序和各会话的子集
- `settingsCases`:`mergeSettings`
