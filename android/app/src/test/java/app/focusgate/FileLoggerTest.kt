package app.focusgate

import app.focusgate.log.FileLogger
import app.focusgate.log.LogLevel
import app.focusgate.log.formatLogClock
import app.focusgate.log.i
import app.focusgate.log.w
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.time.ZoneOffset

/** 文件日志:行格式、按大小滚动、导出顺序、清空,以及磁盘不可写时绝不影响调用方 */
class FileLoggerTest {
    private lateinit var dir: File
    private var nowMs = 0L

    @Before
    fun setUp() {
        dir = Files.createTempDirectory("focusgate-log").toFile()
        nowMs = 0L
    }

    private fun newLogger(maxFileBytes: Long = 1_000_000L, maxFiles: Int = 3, mirror: ((LogLevel, String, String, Throwable?) -> Unit)? = null) =
        FileLogger(dir, maxFileBytes, maxFiles, now = { nowMs }, zone = ZoneOffset.UTC, pid = 7, mirror = mirror)

    private fun exported(log: FileLogger): String {
        val out = ByteArrayOutputStream()
        log.exportTo(out)
        return out.toString(Charsets.UTF_8)
    }

    @Test
    fun 每行带时间_级别_模块_进程号和内容() {
        val log = newLogger()
        log.i("engine", "hello")
        log.w("wake", "late")
        assertEquals(
            listOf(
                "1970-01-01 00:00:00.000 I/engine[7] hello",
                "1970-01-01 00:00:00.000 W/wake[7] late",
            ),
            exported(log).lines().filter { it.isNotEmpty() },
        )
    }

    @Test
    fun 异常的堆栈跟在日志行后面() {
        val log = newLogger()
        log.w("engine", "failed", IllegalStateException("boom"))
        val text = exported(log)
        assertTrue(text.contains("W/engine[7] failed"))
        assertTrue(text.contains("java.lang.IllegalStateException: boom"))
    }

    @Test
    fun 时间戳按调用时刻记录_而不是写盘时刻() {
        val log = newLogger()
        nowMs = 1_000L
        log.i("a", "one")
        nowMs = 61_000L
        log.i("a", "two")
        val lines = exported(log).lines().filter { it.isNotEmpty() }
        assertTrue(lines[0].startsWith("1970-01-01 00:00:01.000"))
        assertTrue(lines[1].startsWith("1970-01-01 00:01:01.000"))
    }

    @Test
    fun 同步镜像到其他出口() {
        val seen = mutableListOf<String>()
        val log = newLogger(mirror = { level, tag, message, _ -> seen += "${level.letter}/$tag $message" })
        log.i("screen", "SCREEN_OFF")
        assertEquals(listOf("I/screen SCREEN_OFF"), seen)
    }

    @Test
    fun 写满后滚动_最旧的被丢弃_导出仍按时间顺序() {
        // 每行约 40 字节,单个文件最多容纳 3 行左右,共保留 3 个文件
        val log = newLogger(maxFileBytes = 130L, maxFiles = 3)
        for (i in 1..30) {
            nowMs = i * 1000L
            log.i("t", "line-%02d".format(i))
        }
        log.flush()

        val files = log.files()
        assertTrue("文件数不超过保留个数: ${files.size}", files.size <= 3)
        assertTrue("总大小受限: ${log.sizeBytes()}", log.sizeBytes() <= 3 * 130L)

        val lines = exported(log).lines().filter { it.isNotEmpty() }
        assertTrue("最新的一行一定保留", lines.last().endsWith("line-30"))
        assertFalse("最旧的一行已被丢弃", lines.any { it.endsWith("line-01") })
        // 保留下来的是连续的最新一段,且顺序正确
        val ids = lines.map { it.substringAfterLast("line-").toInt() }
        assertEquals(ids.sorted(), ids)
        assertEquals((ids.first()..30).toList(), ids)
    }

    @Test
    fun 重新创建后继续追加到同一个文件() {
        newLogger().apply {
            i("a", "first")
            flush()
        }
        val second = newLogger()
        second.i("a", "second")
        val lines = exported(second).lines().filter { it.isNotEmpty() }
        assertEquals(2, lines.size)
        assertTrue(lines[0].endsWith("first"))
        assertTrue(lines[1].endsWith("second"))
    }

    @Test
    fun 清空后没有任何文件_之后还能继续写() {
        val log = newLogger(maxFileBytes = 100L)
        repeat(10) { log.i("a", "line $it") }
        log.flush()
        assertTrue(log.sizeBytes() > 0)

        log.clear()
        assertEquals(0L, log.sizeBytes())
        assertTrue(log.files().isEmpty())

        log.i("a", "after")
        val lines = exported(log).lines().filter { it.isNotEmpty() }
        assertEquals(1, lines.size)
        assertTrue(lines[0].endsWith("after"))
    }

    @Test
    fun 日志目录不可写时不抛异常() {
        // 把“目录”指向一个普通文件,创建目录和打开文件都会失败
        val blocker = File.createTempFile("focusgate-blocker", ".tmp")
        val log = FileLogger(File(blocker, "logs"), now = { nowMs })
        log.i("a", "不会崩溃")
        log.flush()
        assertEquals(0L, log.sizeBytes())
        blocker.delete()
    }

    @Test
    fun 时刻格式化按设备时区() {
        // 2026-12-18 03:58:03 UTC = 11:58:03 (UTC+8)
        val at = java.time.Instant.parse("2026-12-18T03:58:03Z").toEpochMilli()
        assertEquals("11:58:03", formatLogClock(at, 480))
        assertEquals("03:58:03", formatLogClock(at, 0))
        assertEquals("-", formatLogClock(null, 480))
    }
}
