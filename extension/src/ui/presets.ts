import type { MsgKey } from '@/i18n'

/**
 * nameKey: 展示名称的文案键(中英文各一份)
 * hosts: 包含的域名(默认连子域名一起匹配)
 */
export interface Preset {
  nameKey: MsgKey
  hosts: string[]
}

/** 添加网站时的常用预设,点一下就能加入。B 站、知乎排在最前面 */
export const PRESETS: Preset[] = [
  { nameKey: 'preset.bilibili', hosts: ['bilibili.com'] },
  { nameKey: 'preset.zhihu', hosts: ['zhihu.com'] },
  { nameKey: 'preset.douyin', hosts: ['douyin.com'] },
  { nameKey: 'preset.kuaishou', hosts: ['kuaishou.com'] },
  { nameKey: 'preset.xiaohongshu', hosts: ['xiaohongshu.com'] },
  { nameKey: 'preset.weibo', hosts: ['weibo.com'] },
  { nameKey: 'preset.douban', hosts: ['douban.com'] },
  { nameKey: 'preset.youtube', hosts: ['youtube.com'] },
  { nameKey: 'preset.twitter', hosts: ['x.com', 'twitter.com'] },
  { nameKey: 'preset.reddit', hosts: ['reddit.com'] },
  { nameKey: 'preset.instagram', hosts: ['instagram.com'] },
  { nameKey: 'preset.facebook', hosts: ['facebook.com'] },
  { nameKey: 'preset.tiktok', hosts: ['tiktok.com'] },
  { nameKey: 'preset.netflix', hosts: ['netflix.com'] },
  { nameKey: 'preset.hackernews', hosts: ['news.ycombinator.com'] },
]
