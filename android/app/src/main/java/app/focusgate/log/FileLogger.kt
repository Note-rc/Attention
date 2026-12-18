package app.focusgate.log

import java.io.File
import java.io.FileOutputStream
import java.io.OutputStream
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.concurrent.Callable
import java.util.concurrent.ExecutionException
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.TimeUnit

/**
 * 文件日志:追加写到应用私有目录,按大小滚动,同时可以镜像一份到系统日志(logcat)。
 *
 * 为什么要落盘:进程被系统回收、无障碍服务重连之后,logcat 里的历史早就被冲掉了,
 * 而“会话为什么结束”这类问题恰恰需要事后回看,所以日志必须能跨进程重启保留。
 *
 * 怎么看:
 * - 实时:`adb logcat -s FocusGate`
 * - 调试版事后:`adb exec-out run-as app.focusgate cat files/logs/focusgate.log`
 * - 正式版:设置页的“导出日志”
 *
 * 文件布局:focusgate.log 是当前文件,写满后滚动成 focusgate.1.log、focusgate.2.log,
 * 超过保留个数的最旧文件被删除,总占用不超过 maxFileBytes * maxFiles。
 *
 * 所有写入都在一条专用的后台线程里串行执行,调用方不会被磁盘 IO 阻塞。
 *
 * dir: 日志目录,不存在会自动创建
 * maxFileBytes: 单个文件的大小上限(字节)
 * maxFiles: 保留的文件个数(含当前文件),至少为 1
 * now: 当前时间戳,测试里可以替换
 * zone: 日志时间戳使用的时区
 * pid: 写进每一行的进程号,方便看出进程重启
 * mirror: 同步镜像到其他出口(logcat)的回调,为空则不镜像
 */
class FileLogger(
    private val dir: File,
    private val maxFileBytes: Long = DEFAULT_MAX_FILE_BYTES,
    private val maxFiles: Int = DEFAULT_MAX_FILES,
    private val now: () -> Long = System::currentTimeMillis,
    private val zone: ZoneId = ZoneId.systemDefault(),
    private val pid: Int = 0,
    private val mirror: ((LogLevel, String, String, Throwable?) -> Unit)? = null,
) : Logger {
    private val executor: ExecutorService = Executors.newSingleThreadExecutor { r ->
        Thread(r, "focusgate-log").apply { isDaemon = true }
    }
    private val format: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyy-MM-dd HH:mm:ss.SSS").withZone(zone)

    // 以下状态只在写入线程里访问
    private var stream: OutputStream? = null
    private var size = 0L

    init {
        require(maxFiles >= 1) { "maxFiles 至少为 1" }
    }

    override fun log(level: LogLevel, tag: String, message: String, error: Throwable?) {
        try {
            mirror?.invoke(level, tag, message, error)
            val line = buildString {
                append(format.format(Instant.ofEpochMilli(now())))
                append(' ').append(level.letter).append('/').append(tag)
                if (pid != 0) append('[').append(pid).append(']')
                append(' ').append(message)
                if (error != null) append('\n').append(error.stackTraceToString().trimEnd())
            }
            executor.execute { append(line) }
        } catch (e: RejectedExecutionException) {
            // 已经关闭,丢弃
        } catch (e: Exception) {
            // 日志失败不能影响功能
        }
    }

    /** 当前所有日志文件,按时间从旧到新排列 */
    fun files(): List<File> =
        (maxFiles - 1 downTo 0).map { fileOf(it) }.filter { it.isFile }

    /** 日志总大小(字节) */
    fun sizeBytes(): Long = files().sumOf { it.length() }

    /** 等待此前提交的日志全部写入磁盘,导出和测试前调用;等待超时也不抛异常 */
    fun flush() {
        runCatching { runOnWriter { } }
    }

    /**
     * 把全部日志按时间顺序写到输出流,返回写出的字节数。会先等待缓冲的日志落盘。
     * 输出流写失败时抛出异常,由调用方决定怎么提示
     */
    fun exportTo(out: OutputStream): Long = runOnWriter {
        var total = 0L
        for (file in files()) {
            file.inputStream().use { total += it.copyTo(out) }
        }
        total
    }

    /** 清空全部日志 */
    fun clear() {
        runCatching {
            runOnWriter {
                closeStream()
                for (i in 0 until maxFiles) fileOf(i).delete()
                size = 0
            }
        }
    }

    /** 记下一条分隔标记,在每次进程启动时写入,方便在长日志里定位 */
    fun marker(text: String) = log(LogLevel.INFO, "app", "===== $text =====")

    private fun fileOf(index: Int): File = File(dir, if (index == 0) "focusgate.log" else "focusgate.$index.log")

    /** 在写入线程里执行并等待结果,保证与后台写入互斥;block 抛出的异常原样传给调用方 */
    private fun <T> runOnWriter(block: () -> T): T {
        val future = executor.submit(Callable { block() })
        try {
            return future.get(FLUSH_TIMEOUT_SEC, TimeUnit.SECONDS)
        } catch (e: ExecutionException) {
            throw e.cause ?: e
        }
    }

    private fun append(line: String) {
        try {
            val bytes = (line + "\n").toByteArray(Charsets.UTF_8)
            var out = stream ?: openCurrent()
            if (size > 0 && size + bytes.size > maxFileBytes) {
                rotate()
                out = openCurrent()
            }
            out.write(bytes)
            size += bytes.size
        } catch (e: Exception) {
            // 磁盘满或目录被删:关掉流,下一条重新打开
            closeStream()
        }
    }

    private fun openCurrent(): OutputStream {
        dir.mkdirs()
        val file = fileOf(0)
        size = if (file.isFile) file.length() else 0L
        return FileOutputStream(file, true).also { stream = it }
    }

    private fun closeStream() {
        try {
            stream?.close()
        } catch (e: Exception) {
            // 忽略
        }
        stream = null
    }

    /** 当前文件写满:关闭它,旧文件依次后移一位,最旧的被丢弃 */
    private fun rotate() {
        closeStream()
        fileOf(maxFiles - 1).delete()
        for (i in maxFiles - 2 downTo 0) {
            val from = fileOf(i)
            if (from.isFile) from.renameTo(fileOf(i + 1))
        }
        size = 0
    }

    companion object {
        const val DEFAULT_MAX_FILE_BYTES = 1_000_000L
        const val DEFAULT_MAX_FILES = 3
        private const val FLUSH_TIMEOUT_SEC = 5L
    }
}
