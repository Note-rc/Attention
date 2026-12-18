import { fileIo as fs } from '@kit.CoreFileKit'
import { hilog } from '@kit.PerformanceAnalysisKit'
import { util } from '@kit.ArkTS'
import { deviceInfo } from '@kit.BasicServicesKit'
import { FileLogger, LogFs, LogLevel, Logger, NOOP_LOGGER, mergeLogTexts } from '@focusgate/core'

// 诊断日志的真机实现:写沙箱文件 + 镜像到 hilog。
// 文件在 filesDir/logs 下,主进程写 focusgate*.log,守护扩展进程写 ext*.log(两个进程不写同一个文件)。
// hilog 的标签:主进程 FocusGate,扩展 FocusGateExt,格式化必须带 %{public},否则内容会被打码成 <private>。

const DOMAIN: number = 0x0001
/** 日志目录名,位于 filesDir 下 */
const LOG_DIR: string = 'logs'
const MAIN_BASE: string = 'focusgate'
const EXT_BASE: string = 'ext'

/** 进程角色:main 主进程 / ext 守护扩展进程 */
export type LogRole = 'main' | 'ext'

/** LastExitReason 枚举的名字,下标即枚举值,用来在启动日志里看出上次进程为什么退出 */
const EXIT_REASONS: string[] = ['UNKNOWN', 'ABILITY_NOT_RESPONDING', 'NORMAL', 'CPP_CRASH', 'JS_ERROR', 'APP_FREEZE',
  'PERFORMANCE_CONTROL', 'RESOURCE_CONTROL', 'UPGRADE', 'USER_REQUEST', 'SIGNAL']

/**
 * 上次进程退出原因的文字:名字(数值)
 * reason: LaunchParam.lastExitReason 的数值
 */
export function exitReasonText(reason: number): string {
  const name = reason >= 0 && reason < EXIT_REASONS.length ? EXIT_REASONS[reason] : '?'
  return `${name}(${reason})`
}

class SandboxLogFs implements LogFs {
  exists(path: string): boolean {
    return fs.accessSync(path)
  }

  size(path: string): number {
    return fs.statSync(path).size
  }

  append(path: string, text: string): void {
    const file = fs.openSync(path, fs.OpenMode.WRITE_ONLY | fs.OpenMode.CREATE | fs.OpenMode.APPEND)
    try {
      // 不 fsync:写进内核后进程被杀也不会丢,只有整机断电才会丢,换来扩展进程里不多占时间
      fs.writeSync(file.fd, text)
    } finally {
      fs.closeSync(file)
    }
  }

  rename(from: string, to: string): void {
    fs.renameSync(from, to)
  }

  remove(path: string): void {
    if (fs.accessSync(path)) fs.unlinkSync(path)
  }

  makeDir(path: string): void {
    fs.mkdirSync(path)
  }

  readText(path: string): string {
    return fs.readTextSync(path)
  }
}

/** 把每条日志同步镜像到 hilog,方便不拉文件就能 hdc hilog 看 */
class HiLogMirror implements Logger {
  private readonly hilogTag: string

  /**
   * hilogTag: hilog 标签
   */
  constructor(hilogTag: string) {
    this.hilogTag = hilogTag
  }

  log(level: LogLevel, tag: string, message: string): void {
    if (level === 'E') {
      hilog.error(DOMAIN, this.hilogTag, '[%{public}s] %{public}s', tag, message)
    } else if (level === 'W') {
      hilog.warn(DOMAIN, this.hilogTag, '[%{public}s] %{public}s', tag, message)
    } else if (level === 'D') {
      hilog.debug(DOMAIN, this.hilogTag, '[%{public}s] %{public}s', tag, message)
    } else {
      hilog.info(DOMAIN, this.hilogTag, '[%{public}s] %{public}s', tag, message)
    }
  }
}

function tzOffsetNow(): number {
  return -new Date().getTimezoneOffset()
}

/**
 * 应用日志入口:每个进程 open 一次,之后用 get() 取到同一个实例;还没 open 时 get() 是什么都不做的实现,
 * 所以任何代码都可以放心调用,不会因为日志而崩。导出 / 清空 / 大小面向整个日志目录(主进程 + 扩展两组文件)。
 */
export class AppLog {
  private static dir: string = ''
  private static current: FileLogger | undefined = undefined

  /**
   * 打开本进程的日志并写下启动标记(幂等:重复调用返回同一个实例)
   * filesDir: 沙箱 filesDir
   * role: 进程角色
   */
  static open(filesDir: string, role: LogRole): FileLogger {
    const existing = AppLog.current
    if (existing !== undefined) return existing
    AppLog.dir = `${filesDir}/${LOG_DIR}`
    const instance = util.generateRandomUUID().substring(0, 4)
    const mirror = new HiLogMirror(role === 'main' ? 'FocusGate' : 'FocusGateExt')
    const logger = new FileLogger(new SandboxLogFs(), AppLog.dir, role === 'main' ? MAIN_BASE : EXT_BASE, instance, () => Date.now(),
      () => tzOffsetNow(), mirror)
    AppLog.current = logger
    logger.marker(`进程启动 role=${role} inst=${instance} device=${deviceInfo.productModel} os=${deviceInfo.osFullName} tz=${tzOffsetNow()}min`)
    return logger
  }

  /** 本进程的日志;还没 open 时是什么都不做的实现 */
  static get(): Logger {
    const current = AppLog.current
    return current === undefined ? NOOP_LOGGER : current
  }

  /** 两个进程各自一组日志文件的读取视图(只用来读 / 清空,不会写入) */
  private static views(): FileLogger[] {
    const fsImpl = new SandboxLogFs()
    const bases: string[] = [MAIN_BASE, EXT_BASE]
    return bases.map((base: string): FileLogger => new FileLogger(fsImpl, AppLog.dir, base, 'view', () => Date.now(), () => tzOffsetNow()))
  }

  /** 全部日志文件的总字节数 */
  static sizeBytes(): number {
    if (AppLog.dir.length === 0) return 0
    let total = 0
    for (const view of AppLog.views()) total += view.sizeBytes()
    return total
  }

  /** 主进程与扩展进程的日志按时间合并后的文本,用于导出 */
  static exportText(): string {
    if (AppLog.dir.length === 0) return ''
    return mergeLogTexts(AppLog.views().map((view: FileLogger): string => view.readAll()))
  }

  /** 清空全部日志文件,并在本进程日志里留一条标记 */
  static clearAll(): void {
    if (AppLog.dir.length === 0) return
    for (const view of AppLog.views()) view.clear()
    const current = AppLog.current
    if (current !== undefined) current.marker('日志已清空')
  }
}
