import { describe, it, expect } from '@ohos/hypium'
import {
  FileLogger,
  FsmEffect,
  FsmEvent,
  GuardOperation,
  LogFs,
  LogLevel,
  Logger,
  NOOP_LOGGER,
  Session,
  describeEffects,
  describeEvent,
  describeOperation,
  describeSession,
  endReasonOf,
  formatDuration,
  formatLogLine,
  formatLogTimestamp,
  mergeLogTexts,
  planOperations,
  ruleLabel,
  singleLine,
  utf8Length,
  createDefaultRule,
} from '../../Index'

// 诊断日志:行格式、按字节轮转、多文件按时间合并、永不抛异常,以及事件 / 会话 / 守护操作的文字描述

const MIN = 60000

/** 内存里的假文件系统,可注入写入失败 */
class MemoryFs implements LogFs {
  files: Map<string, string> = new Map()
  dirs: Set<string> = new Set()
  failAppend: boolean = false

  exists(path: string): boolean {
    return this.files.has(path) || this.dirs.has(path)
  }
  size(path: string): number {
    return utf8Length(this.files.get(path) ?? '')
  }
  append(path: string, text: string): void {
    if (this.failAppend) throw new Error('disk full')
    this.files.set(path, (this.files.get(path) ?? '') + text)
  }
  rename(from: string, to: string): void {
    const text = this.files.get(from)
    if (text === undefined) throw new Error('no such file')
    this.files.set(to, text)
    this.files.delete(from)
  }
  remove(path: string): void {
    this.files.delete(path)
  }
  makeDir(path: string): void {
    this.dirs.add(path)
  }
  readText(path: string): string {
    const text = this.files.get(path)
    if (text === undefined) throw new Error('no such file')
    return text
  }
}

class RecordingLogger implements Logger {
  lines: string[] = []
  log(level: LogLevel, tag: string, message: string): void {
    this.lines.push(`${level}/${tag} ${message}`)
  }
}

function makeLogger(fs: MemoryFs, maxBytes: number, maxFiles: number, mirror: Logger, clock: number[]): FileLogger {
  return new FileLogger(fs, '/logs', 'focusgate', 'a3f9', () => clock[0], () => 480, mirror, maxBytes, maxFiles)
}

function makeSession(): Session {
  return {
    id: 'ab12cd34-ef56', ruleId: 'r1', startedAt: 0, goalText: '写周报', checkInIntervalMin: 10, nextCheckInAt: 10 * MIN,
    checkIns: [], status: 'active', deviceId: 'dev', schemaVersion: 1, updatedAt: 0, deleted: false,
  }
}

export default function logTest(): void {
  describe('日志:行格式', () => {
    it('时间戳按设备时区(东八区)展开到毫秒', 0, () => {
      // 2026-12-18 06:05:09.007 UTC = 14:05:09.007 +08:00
      const at = Date.UTC(2026, 11, 18, 6, 5, 9, 7)
      expect(formatLogTimestamp(at, 480)).assertEqual('2026-12-18 14:05:09.007')
    })

    it('一行包含级别、标签、进程实例号与消息,换行被压成可见符号', 0, () => {
      const at = Date.UTC(2026, 11, 18, 0, 0, 0, 0)
      expect(formatLogLine(at, 0, 'W', 'engine', 'a3f9', 'x')).assertEqual('2026-12-18 00:00:00.000 W/engine[a3f9] x')
      expect(singleLine('a\nb\r\nc')).assertEqual('a ⏎ b ⏎ c')
    })

    it('时长写成 s / m / h 形式,负数带符号', 0, () => {
      expect(formatDuration(45000)).assertEqual('45s')
      expect(formatDuration(4 * MIN + 12000)).assertEqual('4m12s')
      expect(formatDuration(62 * MIN)).assertEqual('1h02m')
      expect(formatDuration(-30000)).assertEqual('-30s')
    })

    it('UTF-8 字节数:中文 3 字节', 0, () => {
      expect(utf8Length('ab')).assertEqual(2)
      expect(utf8Length('会话')).assertEqual(6)
    })
  })

  describe('日志:文件写入与轮转', () => {
    it('首次写入自动建目录,一行一条,并转发给 mirror', 0, () => {
      const fs = new MemoryFs()
      const mirror = new RecordingLogger()
      const clock: number[] = [Date.UTC(2026, 11, 18, 0, 0, 0, 0)]
      const logger = makeLogger(fs, 1000000, 3, mirror, clock)
      logger.log('I', 'app', '你好')
      expect(fs.dirs.has('/logs')).assertTrue()
      expect(fs.files.get('/logs/focusgate.log')).assertEqual('2026-12-18 08:00:00.000 I/app[a3f9] 你好\n')
      expect(mirror.lines.length).assertEqual(1)
      expect(mirror.lines[0]).assertEqual('I/app 你好')
    })

    it('超过上限时轮转:当前 → .1 → .2,最旧的被丢弃', 0, () => {
      const fs = new MemoryFs()
      const clock: number[] = [0]
      // 每行 39 字节,上限 80 字节 → 每个文件放 2 行,9 行写完只剩最新的 3 个文件(n4 起)
      const logger = makeLogger(fs, 80, 3, NOOP_LOGGER, clock)
      for (let i = 0; i < 9; i++) {
        clock[0] = i * 1000
        logger.log('I', 'app', `n${i}`)
      }
      expect(fs.exists('/logs/focusgate.log')).assertTrue()
      expect(fs.exists('/logs/focusgate.1.log')).assertTrue()
      expect(fs.exists('/logs/focusgate.2.log')).assertTrue()
      expect(fs.exists('/logs/focusgate.3.log')).assertFalse()
      const all = logger.readAll()
      expect(all.indexOf('n8') >= 0).assertTrue()
      expect(all.indexOf('n0') >= 0).assertFalse()
      // 从旧到新:编号只会递增
      let last = -1
      for (const line of all.split('\n')) {
        if (line.length === 0) continue
        const n = parseInt(line.substring(line.lastIndexOf('n') + 1))
        expect(n > last).assertTrue()
        last = n
      }
    })

    it('只保留 1 个文件时,超限后从头写', 0, () => {
      const fs = new MemoryFs()
      const clock: number[] = [0]
      const logger = makeLogger(fs, 80, 1, NOOP_LOGGER, clock)
      for (let i = 0; i < 5; i++) logger.log('I', 'app', `m${i}`)
      expect(fs.files.size).assertEqual(1)
      expect(logger.readAll().indexOf('m4') >= 0).assertTrue()
      expect(logger.readAll().indexOf('m0') >= 0).assertFalse()
    })

    it('写失败时不抛异常,原因记在 lastError,mirror 仍收到', 0, () => {
      const fs = new MemoryFs()
      fs.failAppend = true
      const mirror = new RecordingLogger()
      const logger = makeLogger(fs, 1000000, 3, mirror, [0])
      logger.log('E', 'app', '出错')
      expect(logger.lastError).assertEqual('disk full')
      expect(mirror.lines.length).assertEqual(1)
    })

    it('clear 删除全部文件,sizeBytes 为 0', 0, () => {
      const fs = new MemoryFs()
      const logger = makeLogger(fs, 1000000, 3, NOOP_LOGGER, [0])
      logger.marker('进程启动')
      expect(logger.sizeBytes() > 0).assertTrue()
      logger.clear()
      expect(logger.sizeBytes()).assertEqual(0)
      expect(logger.readAll()).assertEqual('')
    })
  })

  describe('日志:多文件合并', () => {
    it('按时间排序,同一时刻保持传入顺序,续行跟随上一条', 0, () => {
      const main = [
        '2026-12-18 10:00:00.000 I/app[aaaa] 主进程 1',
        '2026-12-18 10:00:05.000 I/app[aaaa] 主进程 2',
        '  续行 A',
      ].join('\n') + '\n'
      const ext = [
        '2026-12-18 10:00:02.000 I/ext[bbbb] 扩展 1',
        '2026-12-18 10:00:05.000 I/ext[bbbb] 扩展 2',
      ].join('\n') + '\n'
      const merged = mergeLogTexts([main, ext]).split('\n')
      expect(merged[0]).assertEqual('2026-12-18 10:00:00.000 I/app[aaaa] 主进程 1')
      expect(merged[1]).assertEqual('2026-12-18 10:00:02.000 I/ext[bbbb] 扩展 1')
      expect(merged[2]).assertEqual('2026-12-18 10:00:05.000 I/app[aaaa] 主进程 2')
      expect(merged[3]).assertEqual('  续行 A')
      expect(merged[4]).assertEqual('2026-12-18 10:00:05.000 I/ext[bbbb] 扩展 2')
    })

    it('空输入返回空串', 0, () => {
      expect(mergeLogTexts([])).assertEqual('')
      expect(mergeLogTexts(['', '\n'])).assertEqual('')
    })
  })

  describe('日志:描述', () => {
    it('事件:带关键参数与时刻,不带目标文字', 0, () => {
      const start: FsmEvent = { type: 'startGoal', at: Date.UTC(2026, 11, 18, 6, 0, 0, 0), intervalMin: 15, goalText: '秘密目标内容' }
      const text = describeEvent(start, 480)
      expect(text).assertEqual('startGoal(interval=15m,goalLen=6)@14:00:00')
      expect(text.indexOf('秘密') >= 0).assertFalse()
      expect(describeEvent({ type: 'answer', at: 0, answer: 'notYet' }, 0)).assertEqual('answer(notYet)@00:00:00')
      expect(describeEvent({ type: 'usageDue', at: 0 }, 0)).assertEqual('usageDue@00:00:00')
    })

    it('效果:拒绝带原因,空列表为 -', 0, () => {
      const effects: FsmEffect[] = [{ type: 'promptCheckIn' }, { type: 'rejected', reason: 'goal_too_short' }]
      expect(describeEffects(effects)).assertEqual('promptCheckIn,rejected(goal_too_short)')
      expect(describeEffects([])).assertEqual('-')
    })

    it('会话:短 ID、已用时长、下次询问的相对时间', 0, () => {
      const s = makeSession()
      const text = describeSession(s, 4 * MIN, 0)
      expect(text.startsWith('sid=ab12cd status=active started=00:00:00 used=4m00s next=00:10:00(+6m00s)')).assertTrue()
      expect(text.indexOf('写周报') >= 0).assertFalse()
      expect(describeSession(undefined, 0, 0)).assertEqual('none')
    })

    it('规则标签:名称加短 ID,找不到规则时用问号', 0, () => {
      const rule = createDefaultRule('abcdef123456', 'dev', 0, '短视频')
      expect(ruleLabel(rule, rule.id)).assertEqual('短视频(abcdef)')
      expect(ruleLabel(undefined, 'abcdef123456')).assertEqual('?(abcdef)')
    })

    it('会话结束原因来自触发事件', 0, () => {
      expect(endReasonOf({ type: 'answer', at: 0, answer: 'done' })).assertEqual('answer_done')
      expect(endReasonOf({ type: 'finish', at: 0, finishAnswer: 'giveUp' })).assertEqual('finish_giveUp')
      expect(endReasonOf({ type: 'tick', at: 0 })).assertEqual('settle_tick')
    })

    it('守护操作:策略带类型与时间窗,限制只写 token 个数', 0, () => {
      const add: GuardOperation = {
        type: 'addStrategy',
        strategy: { name: 'fg_g_ab12', kind: 'startEnd', restriction: 'blocklist', tokens: ['t1', 't2'], startTime: '14:20', endTime: '14:09' },
      }
      expect(describeOperation(add)).assertEqual('addStrategy(fg_g_ab12[startEnd 14:20~14:09 blocklist tokens=2])')
      expect(describeOperation({ type: 'setBlockedApps', tokens: ['secret-token-1', 'secret-token-2', 'x'] })).assertEqual('setBlockedApps(n=3)')
      expect(describeOperation({ type: 'startStrategy', name: 'fg_g_ab12' })).assertEqual('startStrategy(fg_g_ab12)')
      const ops = planOperations({ blockedTokens: [], truncated: false, strategies: [] }, [])
      expect(ops.map((op: GuardOperation): string => describeOperation(op)).join(' ')).assertEqual('setBlockedApps(n=0)')
    })
  })
}
