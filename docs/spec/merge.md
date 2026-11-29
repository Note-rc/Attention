# 合并规则

用于 JSON 导入,以及以后的跨设备同步。首期不做同步,但导入已经走这套逻辑,可以提前验证。

```
pickNewer(a, b) -> a | b
mergeRules(local[], remote[]) -> GuardRule[]
mergeSessions(local[], remote[]) -> Session[]
mergeSettings(local, remote) -> Settings
```

## pickNewer

比较 `updatedAt`,大者胜;相同则比较 `deviceId`,字典序大者胜。结果与参数顺序无关。

## mergeRules

对 `remote` 里的每条规则 `r`,按 `id` 找本地的 `l`:

- 本地没有:加入(`r.targets` 里的设备本地目标先丢弃,见下)。
- `pickNewer(l, r)` 是 `l`:保留本地,不变。
- `pickNewer(l, r)` 是 `r`:整条规则替换为 `r`(包括它的 `updatedAt` 和 `deviceId`,避免同步时来回覆盖),但 `targets` 按“设备本地目标”规则处理。

规则之间不做字段级合并,以较新的一整条为准(设备本地目标除外)。

只在本地存在的规则原样保留。结果顺序:先本地原有顺序,再追加新增的远端规则。

### 设备本地目标

`kind: 'ios' | 'harmony'` 的目标是系统给出的不透明 token,只在生成它的那台设备、那次安装里有意义,导出时已被过滤(见“导出过滤”)。合并时它们**永远以本地为准,从不由远端带入**:

- 远端规则里的 `ios` / `harmony` 目标一律丢弃(符合本规范的导出文件本来就不含它们,这里是对不规范输入的兜底)。
- 远端规则胜出而整条替换时,结果的 `targets` = `r.targets` 中非设备本地的项(保持原顺序),再接上 `l.targets` 中设备本地的项(保持原顺序)。这样别的设备改了规则后再导回来,本机选好的 token 不会丢。
- 远端胜出的是墓碑(`deleted: true`)时,不保留本地的设备本地目标,规则已删除,它们不再有用。
- 本地胜出时规则原样保留,本地的设备本地目标自然保留。
- `android` / `web` 目标不属于设备本地目标,照常随规则整体替换。

结果的 `updatedAt`、`deviceId` 仍取胜出一方,设备本地目标不参与同步元数据的比较,所以重复导入同一批数据结果不变(幂等)。

## mergeSessions

按 `id` 取并集;同一 `id` 取 `pickNewer`。会话只增不改,历史会话不会被覆盖成进行中。仅合并已结束的会话(`status !== 'active'`),远端的进行中会话忽略。

## mergeSettings

取 `pickNewer` 的一份整体替换,`updatedAt` 与 `deviceId` 随之取较新一方。

## 导出过滤

导出 JSON(`version: 1`)时仅包含可同步数据(`rules`、`sessions`、`settings`),不包含本设备 `runtime`:

- 每条规则的 `targets` 过滤掉仅本设备的 `kind: 'ios' | 'harmony'` 目标(设备本地目标),不修改本地原数据;导入时本机的设备本地目标由 `mergeRules` 保留。
- 会话状态一律输出当前枚举(`ended` / `expired`),不再输出旧版 `completed` / `abandoned`。

## 导入校验(跨设备)

导入在调用 `merge*` 之前执行整批原子校验:任意必填结构、枚举或值域不合法时拒绝整份导入并返回 `invalid_json`,本地状态保持不变。

**先做旧版本兼容转换,再校验**:

- 忽略未知扩展字段与旧版冷静期字段(`pendingChange`、`cooldownMin`、`pendingCooldown`)。
- 会话旧状态 `completed` / `abandoned` 统一映射为 `ended`。

**顶层与各实体校验项**:

- **顶层**:JSON 对象,`version === 1`;`rules`、`sessions` 缺省按 `[]`,存在时必须为数组;`settings` 存在时必须为对象。
- **SyncMeta**:`deviceId` 为字符串,`schemaVersion` 与 `updatedAt` 为有限数字,`deleted` 为布尔值。
- **规则(`GuardRule`)**:
  - `id` 非空字符串,`name` 为字符串(未删除规则 `name.trim()` 非空且码点长度 ≤ 30;已删除墓碑规则允许空名),`enabled` 为布尔值。
  - `mode ∈ {'time', 'goal', 'ask'}`,`strictness ∈ {'none', 'friction', 'relaxed'}`。
  - 数值均为整数且在范围内:`durationOptionsMin` 非空且每项 ∈ `[1, 1440]`,`defaultDurationMin ∈ [1, 1440]`,`lockoutMin ∈ [0, 1440]`,`checkInIntervalMin ∈ [1, 120]`,`graceLeaveSec ∈ [0, 3600]`,`maxNotDoneCount ∈ [1, 20]`。
  - `targets` 为数组,每项 `kind ∈ {'web', 'android', 'ios', 'harmony'}`、`value` 为非空字符串、`addedAt` 为有限数字;其他平台目标原样保留,不因本端不生效而拒收。
  - **不做跨规则 `target_conflict` 拒绝**:不同设备可能把同一目标配进不同 `id` 的规则,导入不能直接复用单机编辑器的 `validateRuleDraft` 拒绝整批文件。若合并后两条规则含相同目标,运行时按确定性优先级/顺序匹配,由用户后续在编辑页整理。
- **会话(`Session`)**:`id`、`ruleId` 为非空字符串,`mode ∈ {'time', 'goal'}`,`status ∈ {'active', 'ended', 'expired'}`(合并阶段忽略 `active`),`startedAt` 为有限数字,`checkIns` 为数组且每项含有限数字 `at` 与 `answer ∈ {'done', 'notYet', 'giveUp'}`。
- **设置(`Settings`)**:`notificationsEnabled` 为布尔值,且 `SyncMeta` 类型合法。

合并完成后,各端需立即执行运行态对账:被远端较新记录停用或删除的规则,同步结束其进行中会话并撤销拦截与通知。
