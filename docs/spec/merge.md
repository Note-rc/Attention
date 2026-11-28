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

- 本地没有:加入。
- `pickNewer(l, r)` 是 `l`:保留本地,不变。
- `pickNewer(l, r)` 是 `r`:整条规则替换为 `r`(包括它的 `updatedAt` 和 `deviceId`,避免同步时来回覆盖)。

规则之间不做字段级合并,以较新的一整条为准。

只在本地存在的规则原样保留。结果顺序:先本地原有顺序,再追加新增的远端规则。

## mergeSessions

按 `id` 取并集;同一 `id` 取 `pickNewer`。会话只增不改,历史会话不会被覆盖成进行中。仅合并已结束的会话(`status !== 'active'`),远端的进行中会话忽略。

## mergeSettings

取 `pickNewer` 的一份整体替换,`updatedAt` 与 `deviceId` 随之取较新一方。
