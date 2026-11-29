import { FsmContext, FsmEvent, GuardRule, GuardTarget, RuleRuntime, Session, Settings } from '../../Index'

// 共享测试向量的加载、简写展开和子集匹配,语义见 docs/spec/test-vectors/README.md。
// ArkTS 严格模式下不能按字符串下标访问普通对象,所以向量统一当作 Record<string, Json> 处理。

export type Json = Object | null

export function parseJson(text: string): Json {
  return JSON.parse(text) as Json
}

export function asRecord(v: Json): Record<string, Json> {
  return v as Object as Record<string, Json>
}

export function asArray(v: Json): Json[] {
  return v as Object as Json[]
}

export function asString(v: Json): string {
  return v as Object as string
}

export function asNumber(v: Json): number {
  return v as Object as number
}

export function hasKey(rec: Record<string, Json>, key: string): boolean {
  return Object.keys(rec).indexOf(key) >= 0
}

/** 取字段,不存在时返回 undefined */
export function field(rec: Record<string, Json>, key: string): Json | undefined {
  return hasKey(rec, key) ? rec[key] : undefined
}

function isArrayValue(v: Json): boolean {
  return v !== null && Array.isArray(v)
}

function isObjectValue(v: Json): boolean {
  return v !== null && typeof v === 'object' && !Array.isArray(v)
}

/** 把值转成可读文本,null 与 undefined 单独处理(ArkTS 的 JSON.stringify 不接受它们) */
export function show(v: Json | undefined): string {
  if (v === undefined) return 'undefined'
  if (v === null) return 'null'
  return JSON.stringify(v)
}

/** 把任意对象经过 JSON 往返,得到不含 undefined 字段的纯数据,用来与向量比较 */
export function toJson(value: Object): Json {
  return JSON.parse(JSON.stringify(value)) as Json
}

/** 展开目标简写 `kind:value[/pathPrefix]`(web 目标第一个 `/` 之后是路径前缀) */
export function expandTarget(raw: Json): Json {
  if (typeof raw !== 'string') return raw
  const text = asString(raw)
  const colon = text.indexOf(':')
  const kind = text.slice(0, colon)
  const rest = text.slice(colon + 1)
  const out: Record<string, Json> = {}
  out['kind'] = kind
  out['addedAt'] = 0
  if (kind !== 'web') {
    out['value'] = rest
    return out
  }
  const slash = rest.indexOf('/')
  if (slash < 0) {
    out['value'] = rest
  } else {
    out['value'] = rest.slice(0, slash)
    out['pathPrefix'] = rest.slice(slash)
  }
  return out
}

/** 递归展开所有名为 targets 的数组里的简写 */
export function expandTargetsDeep(v: Json): Json {
  if (isArrayValue(v)) {
    const out: Json[] = []
    for (const item of asArray(v)) out.push(expandTargetsDeep(item))
    return out
  }
  if (isObjectValue(v)) {
    const rec = asRecord(v)
    const out: Record<string, Json> = {}
    for (const k of Object.keys(rec)) {
      if (k === 'targets' && isArrayValue(rec[k])) {
        const expanded: Json[] = []
        for (const item of asArray(rec[k])) expanded.push(expandTarget(item))
        out[k] = expanded
      } else {
        out[k] = expandTargetsDeep(rec[k])
      }
    }
    return out
  }
  return v
}

/** 子集匹配:期望对象的键都要匹配,`null` 表示不存在,数组长度必须相同。匹配返回 null,否则返回描述 */
export function subsetMismatch(expected: Json, actual: Json | undefined, path: string): string | null {
  if (expected === null) {
    return actual === null || actual === undefined ? null : `${path}: 期望不存在,实际为 ${show(actual)}`
  }
  if (isArrayValue(expected)) {
    if (actual === undefined || !isArrayValue(actual)) return `${path}: 期望数组,实际为 ${show(actual)}`
    const exp = asArray(expected)
    const act = asArray(actual)
    if (exp.length !== act.length) {
      return `${path}: 数组长度不同,期望 ${exp.length},实际 ${act.length}(${show(actual)})`
    }
    for (let i = 0; i < exp.length; i++) {
      const err = subsetMismatch(exp[i], act[i], `${path}[${i}]`)
      if (err !== null) return err
    }
    return null
  }
  if (isObjectValue(expected)) {
    if (actual === undefined || !isObjectValue(actual)) return `${path}: 期望对象,实际为 ${show(actual)}`
    const exp = asRecord(expected)
    const act = asRecord(actual)
    for (const k of Object.keys(exp)) {
      const err = subsetMismatch(exp[k], field(act, k), `${path}.${k}`)
      if (err !== null) return err
    }
    return null
  }
  return expected === actual ? null : `${path}: 期望 ${show(expected)},实际 ${show(actual)}`
}

/** 比较并返回期望的断言文本:一致为空串,不一致为带标签的描述,配合 `expect(...).assertEqual('')` 使用 */
export function mismatchText(label: string, expected: Json, actual: Json | undefined): string {
  const err = subsetMismatch(expected, actual, '$')
  return err === null ? '' : `[${label}] ${err}`
}

function merged(base: Json | undefined, overrides: Json | undefined): Record<string, Json> {
  const out: Record<string, Json> = {}
  if (base !== undefined && base !== null) {
    const rec = asRecord(expandTargetsDeep(base))
    for (const k of Object.keys(rec)) out[k] = rec[k]
  }
  if (overrides !== undefined && overrides !== null) {
    const rec = asRecord(expandTargetsDeep(overrides))
    for (const k of Object.keys(rec)) out[k] = rec[k]
  }
  return out
}

/** baseRule 加上用例覆盖得到完整规则 */
export function buildRule(base: Json | undefined, overrides: Json | undefined): GuardRule {
  return merged(base, overrides) as Object as GuardRule
}

/** 会话补齐同步元数据:deviceId=dev-a、schemaVersion=1、deleted=false、updatedAt=0、checkIns=[]、startedAt=0 */
export function buildSession(raw: Json, base: Json | undefined): Session {
  const out: Record<string, Json> = {}
  out['deviceId'] = 'dev-a'
  out['schemaVersion'] = 1
  out['deleted'] = false
  out['updatedAt'] = 0
  out['checkIns'] = []
  out['startedAt'] = 0
  const layers: Json[] = [base === undefined ? null : base, raw]
  for (const layer of layers) {
    if (layer === null) continue
    const rec = asRecord(layer)
    for (const k of Object.keys(rec)) out[k] = rec[k]
  }
  return out as Object as Session
}

/** 用例里的运行态(wakeCases 使用),session 按会话规则补齐 */
export function buildRuntime(raw: Json): RuleRuntime {
  const rec = asRecord(raw)
  const out: Record<string, Json> = {}
  for (const k of Object.keys(rec)) out[k] = rec[k]
  const session = field(rec, 'session')
  if (session !== undefined && session !== null) out['session'] = buildSession(session, undefined) as Object
  return out as Object as RuleRuntime
}

export function buildSettings(base: Json | undefined, overrides: Json): Settings {
  return merged(base, overrides) as Object as Settings
}

export function buildEvent(raw: Json): FsmEvent {
  return raw as Object as FsmEvent
}

export function buildContext(raw: Json): FsmContext {
  return raw as Object as FsmContext
}

export function buildTarget(raw: Json): GuardTarget {
  return expandTarget(raw) as Object as GuardTarget
}
