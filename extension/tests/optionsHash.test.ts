import { describe, expect, it } from 'vitest'
import { buildOptionsHash, parseOptionsHash } from '@/ui/optionsHash'

describe('optionsHash', () => {
  it('新建规则:生成并解析', () => {
    const hash = buildOptionsHash({ kind: 'new', host: 'youtube.com' })
    expect(hash).toBe('#new=youtube.com')
    expect(parseOptionsHash(hash)).toEqual({ kind: 'new', host: 'youtube.com' })
  })

  it('加入已有规则:生成并解析', () => {
    const hash = buildOptionsHash({ kind: 'add', host: 'youtube.com', ruleId: 'rule-1' })
    expect(hash).toBe('#add=youtube.com&rule=rule-1')
    expect(parseOptionsHash(hash)).toEqual({ kind: 'add', host: 'youtube.com', ruleId: 'rule-1' })
  })

  it('特殊字符会被编码并还原', () => {
    const ruleId = 'a&b=c d'
    const hash = buildOptionsHash({ kind: 'add', host: 'x.com', ruleId })
    expect(parseOptionsHash(hash)).toEqual({ kind: 'add', host: 'x.com', ruleId })
  })

  it('兼容旧的 #new=<encodeURIComponent(域名)> 格式', () => {
    expect(parseOptionsHash(`#new=${encodeURIComponent('bilibili.com')}`)).toEqual({ kind: 'new', host: 'bilibili.com' })
  })

  it('缺少规则 ID 的 add 不会被当成加入已有规则', () => {
    expect(parseOptionsHash('#add=youtube.com')).toBeNull()
  })

  it('空、不认识的 hash 返回 null', () => {
    expect(parseOptionsHash('')).toBeNull()
    expect(parseOptionsHash('#')).toBeNull()
    expect(parseOptionsHash('#foo=bar')).toBeNull()
    expect(parseOptionsHash('#new=')).toBeNull()
  })
})
