# 规则修改:收紧立即生效,放宽走冷静期

目的:冲动时不能直接把规则改松。所有修改(包括从别处导入、以后的同步)都走同一套函数。

```
planRuleEdit(current | null, draft, now, ctx) -> GuardRule
applyDuePending(rule, now) -> GuardRule
effectiveView(rule) -> GuardRule
planSettingsEdit(current, draft, now, ctx) -> Settings
applyDueSettings(settings, now) -> Settings
```

`planRuleEdit` 的 `ctx = { deviceId, cooldownMin }`;`planSettingsEdit` 的 `ctx = { deviceId }`。

## 字段方向判定

对每个字段比较 `current` 与 `draft`,结果为 `same`(相同)、`tighten`(收紧)、`loosen`(放宽)、`neutral`(中性):

- `name`:不同即 neutral
- `defaultDurationMin`:不同即 neutral(只是默认选项,约束来自档位)
- `enabled`:`true→false` 为 loosen,`false→true` 为 tighten
- `deleted`:`false→true` 为 loosen,`true→false` 为 tighten
- `mode`:按松紧等级比较,`time=0`、`goal=1`、`ask=1`,等级变大为 loosen,变小为 tighten,等级相同(goal 与 ask 互换)为 neutral
- `durationOptionsMin`:内容相同(忽略顺序)为 same;比较最大值,变大为 loosen,变小为 tighten,最大值相同但内容不同为 neutral
- `lockoutMin`:变小为 loosen,变大为 tighten
- `checkInIntervalMin`:变大为 loosen,变小为 tighten
- `graceLeaveSec`:变大为 loosen,变小为 tighten
- `maxNotDoneCount`:变大为 loosen,变小为 tighten
- `strictness`:`none=0`、`friction=1`、`relaxed=2`,等级变大为 loosen,变小为 tighten

## 目标列表

按目标唯一键比较:

- `added` = draft 里有、current 里没有的目标
- `removed` = current 里有、draft 里没有的目标

添加属于收紧,立即生效;删除属于放宽,进入待生效补丁。

## planRuleEdit

1. `current` 为空(新建规则):返回 `draft`,但清除 `pendingChange`,`updatedAt` 设为 `now`,`deviceId` 设为 `ctx.deviceId`。
2. 令 `immediate` 为 `current` 的副本,`pendingPatch` 为空对象。
3. 逐字段判定:
   - `same`:保持 `immediate` 里 current 的值不变(数组内容相同但顺序不同时,保留 current 的顺序)。
   - `tighten`、`neutral`:把 draft 的值写入 `immediate`。
   - `loosen`:把 draft 的值写入 `pendingPatch`,`immediate` 保持 current 的值。
4. 目标列表:`immediate.targets` = current 的目标(顺序不变)后追加 `added`。若 `removed` 不为空,则 `pendingPatch.targets = draft.targets`。
5. 若 `ctx.cooldownMin === 0`:把 `pendingPatch` 直接并入 `immediate`,不产生 `pendingChange`。
6. 否则若 `pendingPatch` 为空:`immediate.pendingChange` 为空(取消已有的待生效改动)。
7. 否则:若已有的 `current.pendingChange.patch` 与 `pendingPatch` 深度相等,沿用原 `effectiveAt`;否则 `effectiveAt = now + cooldownMin * 60000`。
8. `immediate.updatedAt = now`,`immediate.deviceId = ctx.deviceId`。返回 `immediate`。

界面编辑时,表单初始值取 `effectiveView(rule)`(把 `pendingChange.patch` 覆盖到规则上,结果仍保留 `pendingChange` 字段,方便界面提示“将于何时生效”),这样用户看到的是“将要生效的样子”,把待生效的字段改回原值即可取消它。

## applyDuePending

若 `rule.pendingChange` 存在且 `effectiveAt <= now`:返回 `{ ...rule, ...patch, pendingChange: 空, updatedAt: now }`。否则原样返回。

调用方在应用后若发现规则变为 `enabled=false` 或 `deleted=true`,应结束该规则的进行中会话并清除锁定。

## 全局设置

- `cooldownMin` 变大:立即生效,并取消待生效的缩短。
- `cooldownMin` 变小:放宽。若当前 `cooldownMin === 0` 则立即生效;否则写入 `pendingCooldown = { value, effectiveAt: now + 当前 cooldownMin * 60000 }`(用旧的冷静期去等,而不是新的)。若已有的 `pendingCooldown.value` 与新值相同,沿用原 `effectiveAt`。
- `cooldownMin` 与当前相同:取消待生效的缩短。
- `notificationsEnabled`:任意方向都立即生效。
- 结果的 `updatedAt` 设为 `now`,`deviceId` 设为 `ctx.deviceId`。
- `applyDueSettings`:`pendingCooldown.effectiveAt <= now` 时把 `cooldownMin` 改为 `value` 并清除 `pendingCooldown`。
