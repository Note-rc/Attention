package app.focusgate.engine

import app.focusgate.core.DAY_MS
import app.focusgate.core.MINUTE_MS
import app.focusgate.core.Session
import app.focusgate.core.SessionStatus
import app.focusgate.core.localDayKey
import app.focusgate.core.usedMs

/**
 * count: 打开次数(会话数)
 * minutes: 总使用分钟数
 * expired: 超时被拦截的次数
 */
data class Totals(
    val count: Int = 0,
    val minutes: Int = 0,
    val expired: Int = 0,
)

/**
 * day: 本地日期(YYYY-MM-DD)
 * minutes: 当天总使用分钟数
 * count: 当天打开次数
 */
data class DayBucket(val day: String, val minutes: Int, val count: Int)

/** 实际使用时长:不含离开的时间 */
private fun durationMs(s: Session, now: Long): Long = usedMs(s, now)

/** 汇总一组会话。进行中的会话按 now 计时 */
fun totalsOf(sessions: List<Session>, now: Long): Totals {
    var count = 0
    var ms = 0L
    var expired = 0
    for (s in sessions) {
        count++
        ms += durationMs(s, now)
        if (s.status == SessionStatus.EXPIRED) expired++
    }
    return Totals(count, Math.round(ms.toDouble() / MINUTE_MS).toInt(), expired)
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

/** 会话里记录的应用名,没有名字时退回到包名;没记录应用的旧会话返回 null */
fun targetNameOf(s: Session): String? = s.targetLabel ?: s.targetValue

/**
 * key: 分组依据(targetValue,没记录时为空串)
 * name: 展示用的应用名,没记录时为 null
 * totals: 这个应用的汇总
 */
data class TargetTotals(val key: String, val name: String?, val totals: Totals)

/** 按应用分组汇总,用时多的排前面;没记录应用的旧会话单独归为一组(key 为空串) */
fun perTargetTotals(sessions: List<Session>, now: Long): List<TargetTotals> {
    val names = LinkedHashMap<String, String?>()
    val groups = LinkedHashMap<String, MutableList<Session>>()
    for (s in sessions) {
        val key = s.targetValue ?: ""
        if (key !in groups) names[key] = targetNameOf(s)
        groups.getOrPut(key) { mutableListOf() }.add(s)
    }
    return groups.map { (key, list) -> TargetTotals(key, names[key], totalsOf(list, now)) }
        .sortedWith(compareByDescending<TargetTotals> { it.totals.minutes }.thenByDescending { it.totals.count })
}
