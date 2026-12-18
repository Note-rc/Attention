import { fileIo as fs } from '@kit.CoreFileKit'
import { AppState, Logger, NOOP_LOGGER, dropLegacyData, logE, logI, logW } from '@focusgate/core'

const LOG_TAG: string = 'store'

/**
 * 应用状态的本地持久化:整份 JSON 写到沙箱目录。
 * 写入先落临时文件再 rename 覆盖,避免进程在写入中途被杀导致状态文件损坏。
 */
export class StateStore {
  private readonly path: string
  private readonly tmpPath: string
  private readonly corruptPath: string
  private readonly log: Logger

  /**
   * dir: 沙箱目录(通常取 context.filesDir)
   * log: 诊断日志,默认不记录
   */
  constructor(dir: string, log: Logger = NOOP_LOGGER) {
    this.path = `${dir}/state.json`
    this.tmpPath = `${dir}/state.json.tmp`
    this.corruptPath = `${dir}/state.json.corrupt`
    this.log = log
  }

  /**
   * 读取已保存的状态;文件不存在或内容不是合法状态时返回 undefined。
   * 内容不合法时把原文件改名为 state.json.corrupt 留作取证(否则下一次保存就会把它覆盖掉),并写日志。
   * 旧版本的限定时长会话与规则里的旧字段读入时直接丢弃(见 dropLegacyData),不做迁移。
   */
  load(): AppState | undefined {
    if (!fs.accessSync(this.path)) {
      logI(this.log, LOG_TAG, 'state.json 不存在,将创建新状态')
      return undefined
    }
    let reason = ''
    try {
      const state = JSON.parse(fs.readTextSync(this.path)) as AppState
      if (!Array.isArray(state.rules) || !Array.isArray(state.sessions)) {
        reason = 'rules / sessions 不是数组'
      } else if (state.runtime === undefined || state.settings === undefined) {
        reason = '缺少 runtime / settings'
      } else if (typeof state.deviceId !== 'string' || state.deviceId.length === 0) {
        reason = '缺少 deviceId'
      } else {
        const before = state.sessions.length
        dropLegacyData(state)
        if (state.sessions.length !== before) logW(this.log, LOG_TAG, `丢弃旧版本会话 ${before - state.sessions.length} 条`)
        return state
      }
    } catch (err) {
      reason = `无法解析: ${(err as Error).message}`
    }
    logE(this.log, LOG_TAG, `state.json 不合法(${reason}),将创建新状态;原文件保留为 state.json.corrupt`)
    this.keepCorrupt()
    return undefined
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

  private keepCorrupt(): void {
    try {
      fs.renameSync(this.path, this.corruptPath)
    } catch (err) {
      logE(this.log, LOG_TAG, `保留损坏文件失败: ${(err as Error).message}`)
    }
  }
}
