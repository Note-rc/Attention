/**
 * name: 展示名称
 * hosts: 包含的域名(默认连子域名一起匹配)
 */
export interface Preset {
  name: string
  hosts: string[]
}

/** 添加网站时的常用预设,点一下就能加入 */
export const PRESETS: Preset[] = [
  { name: '抖音', hosts: ['douyin.com'] },
  { name: '快手', hosts: ['kuaishou.com'] },
  { name: 'B 站', hosts: ['bilibili.com'] },
  { name: '小红书', hosts: ['xiaohongshu.com'] },
  { name: '微博', hosts: ['weibo.com'] },
  { name: '知乎', hosts: ['zhihu.com'] },
  { name: '豆瓣', hosts: ['douban.com'] },
  { name: 'YouTube', hosts: ['youtube.com'] },
  { name: 'X / Twitter', hosts: ['x.com', 'twitter.com'] },
  { name: 'Reddit', hosts: ['reddit.com'] },
  { name: 'Instagram', hosts: ['instagram.com'] },
  { name: 'Facebook', hosts: ['facebook.com'] },
  { name: 'TikTok', hosts: ['tiktok.com'] },
  { name: 'Netflix', hosts: ['netflix.com'] },
  { name: 'Hacker News', hosts: ['news.ycombinator.com'] },
]
