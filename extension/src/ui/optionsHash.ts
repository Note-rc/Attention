// 弹窗跳转到设置页时,用地址里的 hash 带上意图。弹窗和设置页共用这里的约定:
//   #new=<域名>                   新建规则,并预先填入该网站
//   #add=<域名>&rule=<规则ID>      把该网站加入已有规则

/**
 * kind: 意图类型(new 新建规则 / add 加入已有规则)
 * host: 要加入的域名
 * ruleId: 目标规则 ID,仅 add 有
 */
export type OptionsIntent =
  | { kind: 'new'; host: string }
  | { kind: 'add'; host: string; ruleId: string }

/** 生成设置页地址里的 hash(含开头的 #) */
export function buildOptionsHash(intent: OptionsIntent): string {
  const params =
    intent.kind === 'new'
      ? new URLSearchParams({ new: intent.host })
      : new URLSearchParams({ add: intent.host, rule: intent.ruleId })
  return `#${params.toString()}`
}

/** 解析设置页地址里的 hash,不认识或缺少必要参数时返回 null */
export function parseOptionsHash(hash: string): OptionsIntent | null {
  const params = new URLSearchParams(hash.replace(/^#/, ''))
  const add = params.get('add')
  const ruleId = params.get('rule')
  if (add && ruleId) return { kind: 'add', host: add, ruleId }
  const created = params.get('new')
  if (created) return { kind: 'new', host: created }
  return null
}
