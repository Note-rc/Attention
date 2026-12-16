import { fileIo as fs } from '@kit.CoreFileKit'
import { AppState, dropLegacyData } from '@focusgate/core'

/**
 * 应用状态的本地持久化:整份 JSON 写到沙箱目录。
 * 写入先落临时文件再 rename 覆盖,避免进程在写入中途被杀导致状态文件损坏。
 */
export class StateStore {
  private readonly path: string
  private readonly tmpPath: string

  /**
   * dir: 沙箱目录(通常取 context.filesDir)
   */
  constructor(dir: string) {
    this.path = `${dir}/state.json`
    this.tmpPath = `${dir}/state.json.tmp`
  }

  /**
   * 读取已保存的状态;文件不存在或内容不是合法状态时返回 undefined。
   * 旧版本的限定时长会话与规则里的旧字段读入时直接丢弃(见 dropLegacyData),不做迁移。
   */
  load(): AppState | undefined {
    if (!fs.accessSync(this.path)) return undefined
    try {
      const state = JSON.parse(fs.readTextSync(this.path)) as AppState
      if (!Array.isArray(state.rules) || !Array.isArray(state.sessions)) return undefined
      if (state.runtime === undefined || state.settings === undefined) return undefined
      if (typeof state.deviceId !== 'string' || state.deviceId.length === 0) return undefined
      dropLegacyData(state)
      return state
    } catch (err) {
      return undefined
    }
  }

  save(state: AppState): void {
    const file = fs.openSync(this.tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(file.fd, JSON.stringify(state))
      fs.fsyncSync(file.fd)
    } finally {
      fs.closeSync(file)
    }
    fs.renameSync(this.tmpPath, this.path)
  }
}
