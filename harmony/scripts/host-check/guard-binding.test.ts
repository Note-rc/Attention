import assert from 'node:assert/strict'
import { GuardKitEnforcer, createDefaultRule, createDefaultSettings, step, stopRule, deleteRule } from '../../.host-check-build/entry-guard/core/Index'
import { createGuardBinding } from '../../.host-check-build/entry-guard/entry/enforcer/GuardBindingFactory'
import { calls, direct, strategies } from './guard-kit-mock'

async function main() {
  Object.assign(globalThis, { canIUse: () => true })
  const rule = createDefaultRule('r1', 'phone', 0)
  rule.targets = [{ kind: 'harmony', value: 'chosen-app', addedAt: 0 }]
  const state = {
    rules: [rule], sessions: [], settings: createDefaultSettings('phone', 0), deviceId: 'phone',
    runtime: { r1: step({ ruleId: rule.id }, rule, {
      type: 'startGoal', at: 1000, sessionId: 'test', goalText: '写完周报初稿', intervalMin: 5,
    }, { deviceId: 'phone', tzOffsetMin: 0 }).runtime },
  }
  const binding = createGuardBinding()!
  const enforcer = new GuardKitEnforcer(binding, () => 1000, () => 0)
  // 模拟上次启动留下的直接限制。
  direct.add('chosen-app')
  await enforcer.sync(state)
  assert.equal(direct.size, 0, '开始目标会话必须显式解除之前的直接限制')
  assert.equal(strategies.get('fg_g_test').appRestrictionType, 2)
  assert.equal(strategies.get('fg_g_test').timeStrategy.type, 1)
  assert.ok(calls.includes('release:chosen-app'))
  // 旧版本留下的限定时长策略(fg_t_ / fg_u_)不再被需要,同步时一并清理。
  await binding.addStrategy({
    name: 'fg_t_legacy', kind: 'startEnd', restriction: 'blocklist', tokens: ['chosen-app'], startTime: '00:10', endTime: '23:59',
  })
  await enforcer.sync(state)
  assert.ok(!strategies.has('fg_t_legacy'), '旧版本的限定时长策略必须被清理')
  assert.ok(strategies.has('fg_g_test'), '现行的目标策略要保留')
  stopRule(state, 'r1', 10000)
  await enforcer.sync(state)
  assert.equal(strategies.size, 0, '停止必须移除后台策略')
  assert.equal(direct.size, 0)
  rule.enabled = true
  await enforcer.sync(state)
  assert.ok(direct.has('chosen-app'), '空闲的启用规则应限制目标')
  deleteRule(state, 'r1', 20000)
  // 模拟删除后重启,不能依赖内存里上次的 token 列表。
  await new GuardKitEnforcer(createGuardBinding()!, () => 21000, () => 0).sync(state)
  assert.equal(direct.size, 0, '删除墓碑保留目标供重启后解除')
  const many = Array.from({ length: 205 }, (_, i) => `app-${i}`)
  many.forEach(token => direct.add(token))
  await binding.setBlockedApps([], many)
  assert.equal(calls.filter(item => item.startsWith('release:app-')).length, 3, '解除操作应按系统上限分批')
  assert.equal(direct.size, 0)
  // 目标本来就没有被限制(停止后再开始):真机整批 401,必须逐个解除并忽略,不能让同步失败。
  calls.length = 0
  direct.add('restricted')
  await binding.setBlockedApps([], ['restricted', 'never-restricted'])
  assert.ok(calls.some(item => item.startsWith('release-fail:restricted,never-restricted')), '应先尝试整批解除')
  assert.equal(direct.size, 0, '逐个解除后受限的 token 也要被解除')
  await binding.setBlockedApps([], ['never-restricted'])
  console.log('guard binding integration: start / stop / delete / restart / release batching / release of unrestricted tokens passed')
}
main().catch(error => { console.error(error); process.exitCode = 1 })
