package app.focusgate.log

import java.time.Instant
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter

/**
 * 日志级别,从低到高。
 *
 * letter: 写进日志行里的单字母标记
 */
enum class LogLevel(val letter: Char) {
    DEBUG('D'),
    INFO('I'),
    WARN('W'),
    ERROR('E'),
}

/**
 * 日志出口。引擎和各平台组件只依赖它,不关心日志最后写到哪里(文件、logcat 还是测试里的内存列表)。
 * 实现必须是线程安全的,而且绝不能抛异常:日志失败不能影响正常功能。
 *
 * level: 日志级别
 * tag: 模块标记,如 engine、a11y、screen、wake
 * message: 日志内容,不要包含用户输入的目标文本等隐私内容
 * error: 关联的异常,没有则为空
 */
interface Logger {
    fun log(level: LogLevel, tag: String, message: String, error: Throwable? = null)
}

/** 什么都不记录,引擎的默认值,单元测试不需要关心日志 */
object NoopLogger : Logger {
    override fun log(level: LogLevel, tag: String, message: String, error: Throwable?) = Unit
}

fun Logger.d(tag: String, message: String) = log(LogLevel.DEBUG, tag, message)

fun Logger.i(tag: String, message: String) = log(LogLevel.INFO, tag, message)

fun Logger.w(tag: String, message: String, error: Throwable? = null) = log(LogLevel.WARN, tag, message, error)

fun Logger.e(tag: String, message: String, error: Throwable? = null) = log(LogLevel.ERROR, tag, message, error)

private val CLOCK_FORMAT: DateTimeFormatter = DateTimeFormatter.ofPattern("HH:mm:ss")

/**
 * 把时间戳按设备时区格式化成 HH:mm:ss,日志里的时刻都用它,空值显示为“-”。
 *
 * at: 时间戳(毫秒),可为空
 * tzOffsetMin: 设备时区相对 UTC 的偏移分钟数
 */
fun formatLogClock(at: Long?, tzOffsetMin: Int): String =
    if (at == null) "-" else CLOCK_FORMAT.format(Instant.ofEpochMilli(at + tzOffsetMin * 60_000L).atZone(ZoneOffset.UTC))
