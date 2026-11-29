import { readFileSync } from 'node:fs'
import { afterEach, describe, expect, it } from 'vitest'
import { en } from '@/i18n/locales/en'
import { zh } from '@/i18n/locales/zh'
import { getLocale, hasKey, resolveLocale, setLocale, setLocalePref, t } from '@/i18n'
import { errorText } from '@/ui/errors'
import { formatMinutes, formatSeconds, statusLabel } from '@/ui/format'
import { modeLabel, strictnessLabel } from '@/ui/describe'
import { PRESETS } from '@/ui/presets'

const placeholders = (text: string) => [...text.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort()
const boldCount = (text: string) => (text.match(/<b>/g) ?? []).length

afterEach(() => setLocale('zh'))

describe('语言解析', () => {
  it('中文系浏览器用中文,其余用英文', () => {
    for (const lang of ['zh', 'zh-CN', 'zh-TW', 'zh-Hans-CN', 'ZH']) expect(resolveLocale('auto', lang)).toBe('zh')
    for (const lang of ['en', 'en-US', 'ja', 'fr', 'zhuang', '']) expect(resolveLocale('auto', lang)).toBe('en')
  })

  it('手动指定的偏好优先于浏览器语言', () => {
    expect(resolveLocale('en', 'zh-CN')).toBe('en')
    expect(resolveLocale('zh', 'en-US')).toBe('zh')
  })

  it('setLocale 切换当前语言', () => {
    setLocale('en')
    expect(getLocale()).toBe('en')
    setLocalePref('zh')
    expect(getLocale()).toBe('zh')
  })
})

describe('词典', () => {
  it('中英文的键完全一致', () => {
    expect(Object.keys(en).sort()).toEqual(Object.keys(zh).sort())
  })

  it('每条文案的占位符和加粗标记中英一致', () => {
    for (const key of Object.keys(zh) as Array<keyof typeof zh>) {
      expect(placeholders(en[key]), `占位符 ${key}`).toEqual(placeholders(zh[key]))
      expect(boldCount(en[key]), `加粗 ${key}`).toBe(boldCount(zh[key]))
    }
  })

  it('没有空文案', () => {
    for (const key of Object.keys(zh) as Array<keyof typeof zh>) {
      expect(zh[key].trim(), `zh ${key}`).not.toBe('')
      expect(en[key].trim(), `en ${key}`).not.toBe('')
    }
  })

  it('应用名:中文叫“注意力”', () => {
    expect(zh['app.name']).toBe('注意力')
    expect(en['app.name']).toBe('Attention')
  })

  it('“回桌面 / 算了”这类生硬的说法已经换掉', () => {
    const all = [...Object.values(zh), ...Object.values(en)].join('\n')
    expect(all).not.toContain('不玩了')
    expect(all).not.toContain('算了')
    expect(all).not.toContain('回桌面')
    expect(all).not.toContain('这会儿先不看了')
  })

  it('核心表达:注意力是稀缺资源,要珍惜使用', () => {
    expect(zh['app.tagline']).toBe('注意力是稀缺资源,要珍惜使用。')
    expect(en['app.tagline']).toBe('Attention is scarce. Spend it on purpose.')
    expect(zh['gate.motto']).toBe(zh['app.tagline'])
    expect(en['gate.motto']).toBe(en['app.tagline'])
    expect(zh['app.description']).toContain(zh['app.tagline'])
  })

  it('不再用“守门 / 紧急解锁 / 放弃”这类执法感的说法', () => {
    const zhAll = Object.values(zh).join('\n')
    for (const word of ['守门', '紧急解锁', '放弃', '锁定', '绕过']) expect(zhAll, `zh 含有 ${word}`).not.toContain(word)
    const enAll = Object.values(en).join('\n')
    for (const word of [/guard/i, /emergency/i, /give up/i, /lockout/i, /bypass/i]) {
      expect(enAll, `en 含有 ${word}`).not.toMatch(word)
    }
  })

  it('扩展简介不超过商店限制的 132 个字符', () => {
    for (const dir of ['zh_CN', 'en']) {
      const file = new URL(`../public/_locales/${dir}/messages.json`, import.meta.url)
      const messages = JSON.parse(readFileSync(file, 'utf8')) as { extDescription: { message: string } }
      expect(messages.extDescription.message.length, dir).toBeLessThanOrEqual(132)
    }
  })
})

describe('t()', () => {
  it('替换占位符,缺少的参数替换成空串', () => {
    expect(t('fmt.minutes', { n: 5 })).toBe('5 分钟')
    expect(t('fmt.minutes')).toBe('{n} 分钟')
    expect(t('fmt.minutes', {})).toBe(' 分钟')
  })

  it('跟随当前语言', () => {
    setLocale('en')
    expect(t('fmt.minutes', { n: 5 })).toBe('5 min')
    expect(t('gate.leave')).toBe('Not now')
  })

  it('hasKey 区分有无文案', () => {
    expect(hasKey('err.locked')).toBe(true)
    expect(hasKey('err.nope')).toBe(false)
  })
})

describe('界面辅助函数跟随语言', () => {
  it('时长、状态、模式', () => {
    expect(formatMinutes(90)).toBe('1 小时 30 分钟')
    expect(statusLabel('expired')).toBe('时间到')
    expect(modeLabel('goal')).toBe('带着目标')
    expect(strictnessLabel('friction')).toBe('冷静后可用')
    setLocale('en')
    expect(formatMinutes(90)).toBe('1 h 30 min')
    expect(formatSeconds(30)).toBe('30 s')
    expect(statusLabel('expired')).toBe("Time's up")
    expect(modeLabel('goal')).toBe('Bring a goal')
  })

  it('错误提示:有文案用文案,没有则带上代码', () => {
    expect(errorText({ ok: false, error: 'locked' } as never)).toBe(zh['err.locked'])
    setLocale('en')
    expect(errorText({ ok: false, error: 'locked' } as never)).toBe(en['err.locked'])
    expect(errorText({ ok: false, error: 'brand_new_code' } as never)).toContain('brand_new_code')
  })
})

describe('常用网站预设', () => {
  const find = (key: string) => PRESETS.find((p) => p.nameKey === key)

  it('包含 B 站和知乎,并且排在最前面', () => {
    expect(find('preset.bilibili')?.hosts).toContain('bilibili.com')
    expect(find('preset.zhihu')?.hosts).toContain('zhihu.com')
    expect(PRESETS[0].nameKey).toBe('preset.bilibili')
    expect(PRESETS[1].nameKey).toBe('preset.zhihu')
  })

  it('每个预设都有两种语言的名字,域名不重复', () => {
    const seen = new Set<string>()
    for (const p of PRESETS) {
      expect(zh[p.nameKey]).toBeTruthy()
      expect(en[p.nameKey]).toBeTruthy()
      for (const h of p.hosts) {
        expect(seen.has(h), `重复域名 ${h}`).toBe(false)
        seen.add(h)
      }
    }
  })
})
