import { fileIo as fs } from '@kit.CoreFileKit'
import { util } from '@kit.ArkTS'
import { INBOX_DIR, InboxEntry, Logger, NOOP_LOGGER, inboxFileName, logW, parseInboxEntry, serializeInboxEntry } from '@focusgate/core'

/**
 * file: inbox 目录下的文件名
 * entry: 解析后的事件
 */
export interface InboxItem {
  file: string
  entry: InboxEntry
}

/**
 * 扩展与主进程共用的 inbox 目录:扩展 append,主进程 readAll 后逐个 remove。
 * 每个事件独立成文件,先写临时文件再改名,两个进程之间不会交叉改同一个文件。
 */
export class InboxStore {
  private readonly dir: string
  private readonly flagPath: string
  private readonly log: Logger

  /**
   * filesDir: 当前进程看到的沙箱 filesDir(扩展与主进程是否同一目录由真机验证)
   * log: 诊断日志,默认不记录
   */
  constructor(filesDir: string, log: Logger = NOOP_LOGGER) {
    this.dir = `${filesDir}/${INBOX_DIR}`
    this.flagPath = `${filesDir}/notify.flag`
    this.log = log
  }

  /**
   * 通知开关的旁路文件:扩展进程只有几十毫秒,不能读取解析整个 state.json,
   * 所以主进程把 Settings.notificationsEnabled 同步写到这个小文件,扩展只读它。
   * enabled: 是否允许发通知
   */
  writeNotifyFlag(enabled: boolean): void {
    const file = fs.openSync(this.flagPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(file.fd, enabled ? '1' : '0')
    } finally {
      fs.closeSync(file)
    }
  }

  /** 读取通知开关,文件不存在或读取失败时按默认(开)处理 */
  notifyEnabled(): boolean {
    try {
      if (!fs.accessSync(this.flagPath)) return true
      return fs.readTextSync(this.flagPath).trim() !== '0'
    } catch (err) {
      return true
    }
  }

  /** inbox 目录的绝对路径,诊断用 */
  path(): string {
    return this.dir
  }

  /**
   * 追加一个事件
   * entry: 事件
   */
  append(entry: InboxEntry): void {
    this.ensureDir()
    const nonce = util.generateRandomUUID()
    const finalPath = `${this.dir}/${inboxFileName(entry, nonce)}`
    const tmpPath = `${this.dir}/.tmp_${nonce.split('-').join('')}`
    const file = fs.openSync(tmpPath, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC)
    try {
      fs.writeSync(file.fd, serializeInboxEntry(entry))
      fs.fsyncSync(file.fd)
    } finally {
      fs.closeSync(file)
    }
    fs.renameSync(tmpPath, finalPath)
  }

  /**
   * 按时间顺序读出全部事件;损坏的文件会被直接删除,避免反复解析
   */
  readAll(): InboxItem[] {
    if (!fs.accessSync(this.dir)) return []
    const names = fs.listFileSync(this.dir).filter((name: string) => name.endsWith('.json'))
    names.sort()
    const items: InboxItem[] = []
    for (const name of names) {
      let entry: InboxEntry | undefined = undefined
      try {
        entry = parseInboxEntry(fs.readTextSync(`${this.dir}/${name}`))
      } catch (err) {
        entry = undefined
      }
      if (entry === undefined) {
        // 事件丢了会让会话少一次打断,必须留下痕迹
        logW(this.log, 'inbox', `事件文件损坏,已删除 file=${name}`)
        this.remove(name)
      } else {
        items.push({ file: name, entry: entry })
      }
    }
    return items
  }

  /**
   * 删除已处理的事件文件
   * file: 文件名
   */
  remove(file: string): void {
    try {
      fs.unlinkSync(`${this.dir}/${file}`)
    } catch (err) {
      // 另一端已经删掉或文件不存在,视为已处理
    }
  }

  /** 清空 inbox */
  clear(): void {
    if (!fs.accessSync(this.dir)) return
    for (const name of fs.listFileSync(this.dir)) {
      this.remove(name)
    }
  }

  private ensureDir(): void {
    if (!fs.accessSync(this.dir)) fs.mkdirSync(this.dir)
  }
}
