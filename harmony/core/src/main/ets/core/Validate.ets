import { ExportPayload } from './Types'
import { goalLength } from './Fsm'

// 跨设备导入校验(ArkTS 严格模式),规范见 docs/spec/merge.md。

function isIntInRange(n: number, min: number, max: number): boolean {
  return Number.isInteger(n) && n >= min && n <= max
}

export function isValidImportPayload(data: ExportPayload): boolean {
  if (data.version !== 1) return false
  for (const r of data.rules) {
    if (r.id.trim().length === 0) return false
    if (!r.deleted) {
      const len = goalLength(r.name)
      if (len === 0 || len > 30) return false
    }
    if (r.durationOptionsMin.length === 0) return false
    for (const d of r.durationOptionsMin) {
      if (!isIntInRange(d, 1, 1440)) return false
    }
    if (!isIntInRange(r.defaultDurationMin, 1, 1440)) return false
    if (!isIntInRange(r.lockoutMin, 0, 1440)) return false
    if (!isIntInRange(r.checkInIntervalMin, 1, 120)) return false
    if (!isIntInRange(r.graceLeaveSec, 0, 3600)) return false
    if (!isIntInRange(r.maxNotDoneCount, 1, 20)) return false
    for (const tg of r.targets) {
      if (tg.value.trim().length === 0) return false
    }
  }
  for (const s of data.sessions) {
    if (s.id.trim().length === 0 || s.ruleId.trim().length === 0) return false
  }
  return true
}
