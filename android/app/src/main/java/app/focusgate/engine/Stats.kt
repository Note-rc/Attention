package app.focusgate.engine

import app.focusgate.core.DAY_MS
import app.focusgate.core.MINUTE_MS
import app.focusgate.core.Session
import app.focusgate.core.SessionMode
import app.focusgate.core.SessionStatus
import app.focusgate.core.localDayKey
import app.focusgate.core.usedMs

/**
 * count: 打开次数(会话数)
 * minutes: 总使用分钟数
 * goalTotal: 已结束的目标会话数
 * goalDone: 其中完成的目标会话数
 * expired: 超时被拦截的次数
 * abandoned: 放弃的次数
 */
data class Totals(
    val count: Int = 0,
    val minutes: Int = 0,
    val goalTotal: Int = 0,
    val goalDone: Int = 0,
    val expired: Int = 0,
    val abandoned: Int = 0,
)

/**
 * day: 本地日期(YYYY-MM-DD)
 * minutes: 当天总使用分钟数
 * count: 当天打开次数
 */
data class DayBucket(val day: String, val minutes: Int, val count: Int)

/** 实际使用时长:不含离开的时间 */
private fun durationMs(s: Session, now: Long): Long = usedMs(s, now)

/** 汇总一组会话。进行中的会话按 now 计时,但不计入完成率 */
fun totalsOf(sessions: List<Session>, now: Long): Totals {
    var count = 0
    var ms = 0L
    var goalTotal = 0
    var goalDone = 0
    var expired = 0
    var abandoned = 0
    for (s in sessions) {
        count++
        ms += durationMs(s, now)
        if (s.status == SessionStatus.EXPIRED) expired++
        if (s.status == SessionStatus.ABANDONED) abandoned++
        if (s.mode == SessionMode.GOAL && (s.status == SessionStatus.COMPLETED || s.status == SessionStatus.ABANDONED)) {
            goalTotal++
            if (s.status == SessionStatus.COMPLETED) goalDone++
        }
    }
    return Totals(count, Math.round(ms.toDouble() / MINUTE_MS).toInt(), goalTotal, goalDone, expired, abandoned)
}

/** 最近 days 天(含今天)每天的使用情况,按日期从早到晚排列,没有数据的日期补零 */
fun dailyBuckets(sessions: List<Session>, now: Long, tzOffsetMin: Int, days: Int): List<DayBucket> {
    val order = mutableListOf<String>()
    val ms = HashMap<String, Long>()
    val counts = HashMap<String, Int>()
    for (i in days - 1 downTo 0) {
        val day = localDayKey(now - i * DAY_MS, tzOffsetMin)
        if (day !in ms) {
            ms[day] = 0
            counts[day] = 0
            order += day
        }
    }
    for (s in sessions) {
        val day = localDayKey(s.startedAt, tzOffsetMin)
        if (day !in ms) continue
        counts[day] = counts.getValue(day) + 1
        ms[day] = ms.getValue(day) + durationMs(s, now)
    }
    return order.map { DayBucket(it, Math.round(ms.getValue(it).toDouble() / MINUTE_MS).toInt(), counts.getValue(it)) }
}

/** 取开始时间在最近 days 天内(含今天)的会话 */
fun withinDays(sessions: List<Session>, now: Long, tzOffsetMin: Int, days: Int): List<Session> {
    val first = localDayKey(now - (days - 1) * DAY_MS, tzOffsetMin)
    return sessions.filter { localDayKey(it.startedAt, tzOffsetMin) >= first }
}
