import { describe, it, expect } from '@ohos/hypium'
import { GuardRule, Session, Settings, mergeRules, mergeSessions, mergeSettings, pickNewer } from '../../Index'
import { MERGE_VECTOR } from './vectors/VectorData'
import {
  asArray,
  asRecord,
  asString,
  buildRule,
  buildSession,
  buildSettings,
  expandTargetsDeep,
  mismatchText,
  parseJson,
  toJson,
} from './VectorHarness'

// 合并:跑与其他端同一份 docs/spec/test-vectors/merge.json,并检查重复合并的幂等性

export default function mergeVectorTest(): void {
  const vector = asRecord(parseJson(MERGE_VECTOR))

  describe('mergeRules 向量', () => {
    for (const raw of asArray(vector['ruleCases'])) {
      const c = asRecord(raw)
      it(asString(c['name']), 0, () => {
        const local: GuardRule[] = asArray(c['local']).map((o) => buildRule(vector['baseRule'], o))
        const remote: GuardRule[] = asArray(c['remote']).map((o) => buildRule(vector['baseRule'], o))
        const result = mergeRules(local, remote)
        expect(mismatchText('mergeRules', expandTargetsDeep(c['expect']), toJson(result))).assertEqual('')
        // 幂等:再合并一次同样的远端数据,结果不变
        expect(JSON.stringify(mergeRules(result, remote))).assertEqual(JSON.stringify(result))
      })
    }
  })

  describe('mergeSessions 向量', () => {
    for (const raw of asArray(vector['sessionCases'])) {
      const c = asRecord(raw)
      it(asString(c['name']), 0, () => {
        const local: Session[] = asArray(c['local']).map((o) => buildSession(o, vector['baseSession']))
        const remote: Session[] = asArray(c['remote']).map((o) => buildSession(o, vector['baseSession']))
        const result = mergeSessions(local, remote)
        expect(mismatchText('mergeSessions', c['expect'], toJson(result))).assertEqual('')
        expect(JSON.stringify(mergeSessions(result, remote))).assertEqual(JSON.stringify(result))
      })
    }
  })

  describe('mergeSettings 向量', () => {
    for (const raw of asArray(vector['settingsCases'])) {
      const c = asRecord(raw)
      it(asString(c['name']), 0, () => {
        const local: Settings = buildSettings(vector['baseSettings'], c['local'])
        const remote: Settings = buildSettings(vector['baseSettings'], c['remote'])
        expect(mismatchText('mergeSettings', c['expect'], toJson(mergeSettings(local, remote)))).assertEqual('')
      })
    }
  })

  describe('pickNewer', () => {
    const a = parseJson('{"updatedAt":100,"deviceId":"dev-a","schemaVersion":1,"deleted":false}')
    it('结果与参数顺序无关', 0, () => {
      const x = buildSettings(undefined, a)
      const y = buildSettings(undefined, parseJson('{"updatedAt":100,"deviceId":"dev-b","schemaVersion":1,"deleted":false}'))
      const z = buildSettings(undefined, parseJson('{"updatedAt":200,"deviceId":"dev-a","schemaVersion":1,"deleted":false}'))
      expect(pickNewer(x, y) === y).assertTrue()
      expect(pickNewer(y, x) === y).assertTrue()
      expect(pickNewer(x, z) === z).assertTrue()
      expect(pickNewer(z, x) === z).assertTrue()
    })
  })
}
