import type { Engine } from './engine'
import type { Message, ResponseMap } from './messages'

/** 把消息分发给引擎。纯逻辑,不依赖浏览器接口,方便测试 */
export async function handleMessage(
  engine: Engine,
  msg: Message,
  tabId?: number,
): Promise<ResponseMap[Message['type']]> {
  switch (msg.type) {
    case 'gate:open':
      return engine.gateOpen(msg.ruleId)
    case 'blocked:info':
      return engine.blockedInfo(msg.ruleId)
    case 'session:startTime':
      return engine.startTime(msg.ruleId, msg.durationMin, msg.url)
    case 'session:startGoal':
      return engine.startGoal(msg.ruleId, msg.goalText, msg.intervalMin, msg.url)
    case 'session:answer':
      return engine.answer(msg.ruleId, msg.answer)
    case 'session:finish':
      return engine.finish(msg.ruleId, msg.answer)
    case 'session:emergencyUnlock':
      return engine.emergencyUnlock(msg.ruleId, msg.url)
    case 'page:getState':
      return engine.pageState(msg.url, tabId)
    case 'page:tick':
      await engine.tick()
      return { ok: true }
    case 'rule:save':
      return engine.saveRule(msg.draft)
    case 'settings:save':
      return engine.saveSettings(msg.draft)
    case 'data:export':
      return engine.exportData()
    case 'data:import':
      return engine.importData(msg.json)
  }
}
