import { readFileSync } from 'node:fs'
import { fileURLToPath } from 'node:url'
import type { GuardRule, GuardTarget, Session, Settings } from '@/core/types'

// 测试向量的加载、简写展开和子集匹配,语义见 docs/spec/test-vectors/README.md。

const VECTOR_DIR = fileURLToPath(new URL('../../../docs/spec/test-vectors/', import.meta.url))

// eslint-disable-next-line @typescript-eslint/no-explicit-any
export function loadVector(name: string): any {
  return JSON.parse(readFileSync(`${VECTOR_DIR}${name}`, 'utf-8'))
}

/** 展开目标简写 `kind:value[/pathPrefix]` */
export function expandTarget(t: string | GuardTarget): GuardTarget {
  if (typeof t !== 'string') return t
  const colon = t.indexOf(':')
  const kind = t.slice(0, colon) as GuardTarget['kind']
  const rest = t.slice(colon + 1)
  if (kind !== 'web') return { kind, value: rest, addedAt: 0 }
  const slash = rest.indexOf('/')
  if (slash < 0) return { kind, value: rest, addedAt: 0 }
  return { kind, value: rest.slice(0, slash), pathPrefix: rest.slice(slash), addedAt: 0 }
}

/** 递归展开对象里所有名为 targets 的字符串数组 */
export function expandTargetsDeep<T>(value: T): T {
  if (Array.isArray(value)) return value.map((v) => expandTargetsDeep(v)) as unknown as T
  if (value && typeof value === 'object') {
    const out: Record<string, unknown> = {}
    for (const [k, v] of Object.entries(value as Record<string, unknown>)) {
      if (k === 'targets' && Array.isArray(v)) out[k] = v.map((x) => expandTarget(x as string | GuardTarget))
      else out[k] = expandTargetsDeep(v)
    }
    return out as T
  }
  return value
}

export function buildRule(base: object, overrides: object = {}): GuardRule {
  return { ...(expandTargetsDeep(base) as object), ...(expandTargetsDeep(overrides) as object) } as GuardRule
}

export function buildSettings(base: object, overrides: object = {}): Settings {
  return { ...base, ...overrides } as Settings
}

export function buildSession(overrides: object = {}, base: object = {}): Session {
  return {
    deviceId: 'dev-a',
    schemaVersion: 1,
    deleted: false,
    updatedAt: 0,
    checkIns: [],
    startedAt: 0,
    ...base,
    ...overrides,
  } as unknown as Session
}

/** 子集匹配,返回错误描述,匹配则返回 null */
export function subsetMismatch(expected: unknown, actual: unknown, path = '$'): string | null {
  if (expected === null) {
    return actual === null || actual === undefined ? null : `${path}: 期望不存在,实际为 ${JSON.stringify(actual)}`
  }
  if (Array.isArray(expected)) {
    if (!Array.isArray(actual)) return `${path}: 期望数组,实际为 ${JSON.stringify(actual)}`
    if (expected.length !== actual.length) {
      return `${path}: 数组长度不同,期望 ${expected.length},实际 ${actual.length}(${JSON.stringify(actual)})`
    }
    for (let i = 0; i < expected.length; i++) {
      const err = subsetMismatch(expected[i], actual[i], `${path}[${i}]`)
      if (err) return err
    }
    return null
  }
  if (typeof expected === 'object') {
    if (typeof actual !== 'object' || actual === null) return `${path}: 期望对象,实际为 ${JSON.stringify(actual)}`
    for (const [k, v] of Object.entries(expected as Record<string, unknown>)) {
      const err = subsetMismatch(v, (actual as Record<string, unknown>)[k], `${path}.${k}`)
      if (err) return err
    }
    return null
  }
  return expected === actual ? null : `${path}: 期望 ${JSON.stringify(expected)},实际 ${JSON.stringify(actual)}`
}

export function expectSubset(expected: unknown, actual: unknown, label = ''): void {
  const err = subsetMismatch(expected, actual)
  if (err) throw new Error(`${label ? `[${label}] ` : ''}${err}`)
}
