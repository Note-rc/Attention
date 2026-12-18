// 仅用于宿主机端到端测试,不进入 HAP:把 entry 用到的系统 Kit 换成 Node 实现 / 记录桩。
// fileIo 映射到 Node 的真实文件系统,所以日志的追加写入、轮转和 inbox 的落盘用的是真文件。
import * as nodefs from 'node:fs'
import { randomUUID } from 'node:crypto'

export const hilogCalls: { level: string; fmt: string; args: unknown[] }[] = []
const record = (level: string) => (_domain: number, _tag: string, fmt: string, ...args: unknown[]) => {
  hilogCalls.push({ level, fmt, args })
}
export const hilog = { debug: record('D'), info: record('I'), warn: record('W'), error: record('E') }

export const util = { generateRandomUUID: () => randomUUID() }
export const deviceInfo = { productModel: 'HOST-TEST', osFullName: 'HostOS 0.0' }

export const common = {}
export const wantAgent = {
  OperationType: { START_ABILITY: 1 },
  WantAgentFlags: { UPDATE_PRESENT_FLAG: 2 },
  async getWantAgent() { return {} },
}
export const published: unknown[] = []
export const notificationManager = {
  ContentType: { NOTIFICATION_CONTENT_BASIC_TEXT: 1 },
  async publish(request: unknown) { published.push(request) },
  async isNotificationEnabled() { return true },
  async requestEnableNotification() {},
}

const O = nodefs.constants
const OPEN_MODE = { READ_ONLY: 0, WRITE_ONLY: 1, READ_WRITE: 2, CREATE: 64, TRUNC: 512, APPEND: 1024 }
export const fileIo = {
  OpenMode: OPEN_MODE,
  accessSync: (path: string) => nodefs.existsSync(path),
  readTextSync: (path: string) => nodefs.readFileSync(path, 'utf8'),
  statSync: (path: string) => nodefs.statSync(path),
  openSync: (path: string, mode: number) => {
    const access = mode & 3
    let flags = access === 0 ? O.O_RDONLY : access === 1 ? O.O_WRONLY : O.O_RDWR
    if (mode & OPEN_MODE.CREATE) flags |= O.O_CREAT
    if (mode & OPEN_MODE.TRUNC) flags |= O.O_TRUNC
    if (mode & OPEN_MODE.APPEND) flags |= O.O_APPEND
    return { fd: nodefs.openSync(path, flags, 0o644) }
  },
  writeSync: (fd: number, data: string) => nodefs.writeSync(fd, data),
  fsyncSync: (fd: number) => nodefs.fsyncSync(fd),
  closeSync: (file: { fd: number } | number) => nodefs.closeSync(typeof file === 'number' ? file : file.fd),
  renameSync: (from: string, to: string) => nodefs.renameSync(from, to),
  mkdirSync: (path: string) => nodefs.mkdirSync(path),
  listFileSync: (path: string) => nodefs.readdirSync(path),
  unlinkSync: (path: string) => nodefs.unlinkSync(path),
}
export const picker = {}
