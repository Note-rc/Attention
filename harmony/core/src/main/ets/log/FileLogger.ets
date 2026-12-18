import { LogLevel, Logger, NOOP_LOGGER } from './Logger'
import { formatLogLine, utf8Length } from './LogFormat'

// 带大小轮转的文件日志(纯逻辑,文件操作经 LogFs 抽象,宿主机用内存实现测试,真机由 entry 接沙箱文件)。
// 单进程单文件组:主进程写 focusgate*.log,守护扩展进程写 ext*.log,两个进程不会写同一个文件,
// 导出时再按时间合并(见 mergeLogTexts)。写入是同步的:扩展进程回调后只有几十毫秒,不能依赖异步队列。
// 日志绝不能影响业务:任何异常都吞掉,只记到 lastError。

/**
 * exists: 路径是否存在
 * size: 文件字节数
 * append: 在文件末尾追加文本,文件不存在时创建
 * rename: 重命名(目标已存在时覆盖)
 * remove: 删除文件,不存在视为成功
 * makeDir: 创建目录
 * readText: 读取全部文本
 */
export interface LogFs {
  exists(path: string): boolean
  size(path: string): number
  append(path: string, text: string): void
  rename(from: string, to: string): void
  remove(path: string): void
  makeDir(path: string): void
  readText(path: string): string
}

/** 单个日志文件的默认上限(字节) */
export const DEFAULT_LOG_FILE_BYTES: number = 1000000
/** 默认保留的文件个数(当前文件加历史文件) */
export const DEFAULT_LOG_FILES: number = 3

export class FileLogger implements Logger {
  private readonly fs: LogFs
  private readonly dir: string
  private readonly base: string
  private readonly instance: string
  private readonly now: () => number
  private readonly tzOffsetMin: () => number
  private readonly mirror: Logger
  private readonly maxFileBytes: number
  private readonly maxFiles: number
  private dirReady: boolean = false
  /** 最近一次写日志失败的原因,空串表示正常;日志自己出问题时只能留在这里 */
  lastError: string = ''

  /**
   * fs: 文件操作
   * dir: 日志目录,不存在时自动创建
   * base: 文件名主干,生成 <base>.log / <base>.1.log / <base>.2.log,数字越大越旧
   * instance: 进程实例号,写进每一行,用来看出进程重启
   * now: 当前时间戳来源
   * tzOffsetMin: 设备时区偏移分钟数来源
   * mirror: 每条日志写完后同步转发给它(真机上是 hilog),默认不转发
   * maxFileBytes: 单个文件字节上限,写入会超过时先轮转
   * maxFiles: 保留的文件个数(含当前文件)
   */
  constructor(fs: LogFs, dir: string, base: string, instance: string, now: () => number, tzOffsetMin: () => number,
    mirror: Logger = NOOP_LOGGER, maxFileBytes: number = DEFAULT_LOG_FILE_BYTES, maxFiles: number = DEFAULT_LOG_FILES) {
    this.fs = fs
    this.dir = dir
    this.base = base
    this.instance = instance
    this.now = now
    this.tzOffsetMin = tzOffsetMin
    this.mirror = mirror
    this.maxFileBytes = maxFileBytes
    this.maxFiles = Math.max(1, maxFiles)
  }

  log(level: LogLevel, tag: string, message: string): void {
    try {
      const line = formatLogLine(this.now(), this.tzOffsetMin(), level, tag, this.instance, message) + '\n'
      this.write(line)
    } catch (err) {
      this.lastError = (err as Error).message
    }
    try {
      this.mirror.log(level, tag, message)
    } catch (err) {
      this.lastError = (err as Error).message
    }
  }

  /**
   * 写一条醒目的分隔标记(进程启动、手动清空等),方便在长日志里定位
   * text: 标记内容
   */
  marker(text: string): void {
    this.log('I', 'app', `===== ${text} =====`)
  }

  /** 现存的日志文件路径,从旧到新 */
  paths(): string[] {
    const out: string[] = []
    for (let i = this.maxFiles - 1; i >= 0; i--) {
      const path = this.pathOf(i)
      try {
        if (this.fs.exists(path)) out.push(path)
      } catch (err) {
        this.lastError = (err as Error).message
      }
    }
    return out
  }

  /** 现存日志文件的总字节数 */
  sizeBytes(): number {
    let total = 0
    for (const path of this.paths()) {
      try {
        total += this.fs.size(path)
      } catch (err) {
        this.lastError = (err as Error).message
      }
    }
    return total
  }

  /** 读出全部日志文本,从旧到新;读不出的文件跳过 */
  readAll(): string {
    let text = ''
    for (const path of this.paths()) {
      try {
        const part = this.fs.readText(path)
        text += part.endsWith('\n') || part.length === 0 ? part : part + '\n'
      } catch (err) {
        this.lastError = (err as Error).message
      }
    }
    return text
  }

  /** 删除全部日志文件 */
  clear(): void {
    for (const path of this.paths()) {
      try {
        this.fs.remove(path)
      } catch (err) {
        this.lastError = (err as Error).message
      }
    }
  }

  private pathOf(index: number): string {
    return index === 0 ? `${this.dir}/${this.base}.log` : `${this.dir}/${this.base}.${index}.log`
  }

  private write(line: string): void {
    if (!this.dirReady) {
      if (!this.fs.exists(this.dir)) this.fs.makeDir(this.dir)
      this.dirReady = true
    }
    this.rotateIfNeeded(utf8Length(line))
    this.fs.append(this.pathOf(0), line)
  }

  private rotateIfNeeded(incoming: number): void {
    const current = this.pathOf(0)
    if (!this.fs.exists(current)) return
    const size = this.fs.size(current)
    if (size === 0 || size + incoming <= this.maxFileBytes) return
    const oldest = this.pathOf(this.maxFiles - 1)
    if (this.fs.exists(oldest)) this.fs.remove(oldest)
    for (let i = this.maxFiles - 2; i >= 0; i--) {
      if (this.fs.exists(this.pathOf(i))) this.fs.rename(this.pathOf(i), this.pathOf(i + 1))
    }
  }
}
