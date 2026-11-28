# 合并规则

用于 JSON 导入,以及以后的跨设备同步。首期不做同步,但导入已经走这套逻辑,可以提前验证。

```
pickNewer(a, b) -> a | b
mergeRules(local[], remote[], now, ctx) -> GuardRule[]
mergeSessions(local[], remote[]) -> Session[]
mergeSettings(local, remote, now) -> Settings
```

## pickNewer

比较 `updatedAt`,大者胜;相同则比较 `deviceId`,字典序大者胜。结果与参数顺序无关。

## mergeRules

对 `remote` 里的每条规则 `r`,按 `id` 找本地的 `l`:

- 本地没有:加入,去掉 `pendingChange`(待生效改动只属于本机)。
- `pickNewer(l, r)` 是 `l`:保留本地,不变。
- `pickNewer(l, r)` 是 `r`:**把 `r` 当成一次编辑**,结果为 `planRuleEdit(l, 去掉 pendingChange 的 r, now, ctx)`,然后把结果的 `updatedAt` 和 `deviceId` 设为 `r` 的值(保持远端时间戳,避免同步时来回覆盖)。

这样远端传来的放宽(包括删除、禁用)进入本机冷静期,收紧立即生效,不能通过导入或在另一台设备上改规则来绕过冷静期。

只在本地存在的规则原样保留。结果顺序:先本地原有顺序,再追加新增的远端规则。

## mergeSessions

按 `id` 取并集;同一 `id` 取 `pickNewer`。会话只增不改,历史会话不会被覆盖成进行中。仅合并已结束的会话(`status !== 'active'`),远端的进行中会话忽略。

## mergeSettings

- `notificationsEnabled`:取 `pickNewer` 一方的值。
- `cooldownMin`:远端更新时,把远端的值当成一次设置编辑,走 `planSettingsEdit`(缩短冷静期进入待生效)。
- 结果的 `updatedAt` 与 `deviceId` 取较新一方。
