package app.focusgate.ui

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.focusgate.R
import app.focusgate.Str
import app.focusgate.core.Session
import app.focusgate.core.SessionMode
import app.focusgate.core.SessionStatus
import app.focusgate.core.usedMs
import app.focusgate.data.AppState
import app.focusgate.engine.AppClock
import app.focusgate.engine.Totals
import app.focusgate.engine.dailyBuckets
import app.focusgate.engine.perTargetTotals
import app.focusgate.engine.targetNameOf
import app.focusgate.engine.totalsOf
import app.focusgate.engine.withinDays

private val RANGES = listOf(1 to R.string.stats_range_today, 7 to R.string.stats_range_7, 30 to R.string.stats_range_30)

@Composable
private fun Metric(title: String, value: String, note: String? = null, modifier: Modifier = Modifier) {
    Panel(modifier) {
        Text(title, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(value, style = MaterialTheme.typography.headlineMedium.copy(fontFeatureSettings = "tnum"))
        if (note != null) Text(note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

/** 每日用时柱状图:柱高按区间内最大值归一化,首尾标注日期 */
@Composable
private fun BarChart(values: List<Int>, firstLabel: String, lastLabel: String) {
    val bar = MaterialTheme.colorScheme.primary
    val track = MaterialTheme.colorScheme.surfaceVariant
    val top = values.maxOrNull() ?: 0
    val max = maxOf(1, top)
    Canvas(Modifier.fillMaxWidth().height(132.dp)) {
        if (values.isEmpty()) return@Canvas
        val gap = 6.dp.toPx()
        val width = (size.width - gap * (values.size - 1)) / values.size
        val radius = CornerRadius(7.dp.toPx())
        values.forEachIndexed { i, v ->
            val x = i * (width + gap)
            drawRoundRect(track, Offset(x, 0f), Size(width, size.height), radius)
            val h = if (v == 0) 0f else maxOf(size.height * v / max, 4.dp.toPx())
            if (h > 0f) {
                val brush = Brush.verticalGradient(listOf(bar, bar.copy(alpha = 0.55f)), startY = size.height - h, endY = size.height)
                drawRoundRect(brush, Offset(x, size.height - h), Size(width, h), radius)
            }
        }
    }
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
        Text(firstLabel, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(stringResource(R.string.stats_peak, formatMinutes(top)), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(lastLabel, style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun statusTone(status: SessionStatus): Tone = when (status) {
    SessionStatus.ACTIVE -> Tone.INFO
    SessionStatus.ENDED -> Tone.OK
    SessionStatus.EXPIRED -> Tone.DANGER
}

/**
 * 统计页:选一个时间范围,看打开次数、总用时、超时和放弃次数、每日用时,以及各规则和最近的会话。
 *
 * state: 当前全部状态
 * now: 当前时间,进行中的会话按它计时
 */
@Composable
fun StatsScreen(state: AppState, now: Long, modifier: Modifier = Modifier) {
    var days by rememberSaveable { mutableIntStateOf(7) }
    val tz = AppClock.tzOffsetMin()

    // 已结束的会话 + 进行中的会话
    val all = remember(state.sessions, state.runtime) {
        val active = state.runtime.values.mapNotNull { it.session }.filter { it.status == SessionStatus.ACTIVE }
        state.sessions.filter { !it.deleted } + active
    }
    val inRange = withinDays(all, now, tz, days)
    val totals = totalsOf(inRange, now)
    val buckets = dailyBuckets(all, now, tz, minOf(days, 14))
    val deletedLabel = stringResource(R.string.stats_rule_deleted)
    val ruleName = { id: String -> state.rules.firstOrNull { it.id == id }?.name ?: deletedLabel }
    val perRule = inRange.groupBy { it.ruleId }.map { (id, list) -> Triple(id, totalsOf(list, now), perTargetTotals(list, now)) }.sortedByDescending { it.second.minutes }
    val recent = inRange.sortedByDescending { it.startedAt }.take(30)

    Column(
        modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        SegmentedControl(RANGES.map { it.first }, days, { d -> Str.get(RANGES.first { it.first == d }.second) }, { days = it })

        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Metric(stringResource(R.string.stats_opens), "${totals.count}", modifier = Modifier.weight(1f))
            Metric(stringResource(R.string.stats_total_time), if (totals.minutes == 0 && totals.count > 0) stringResource(R.string.fmt_under_minute) else formatMinutes(totals.minutes), modifier = Modifier.weight(1f))
        }
        Metric(stringResource(R.string.stats_expired), "${totals.expired}", modifier = Modifier.fillMaxWidth())

        if (days > 1) {
            Panel {
                Text(stringResource(R.string.stats_daily), style = MaterialTheme.typography.titleSmall)
                BarChart(buckets.map { it.minutes }, buckets.firstOrNull()?.day?.drop(5).orEmpty(), buckets.lastOrNull()?.day?.drop(5).orEmpty())
            }
        }

        if (perRule.isNotEmpty()) {
            Panel {
                Text(stringResource(R.string.stats_per_rule), style = MaterialTheme.typography.titleSmall)
                perRule.forEachIndexed { i, (id, t, targets) ->
                    if (i > 0) HorizontalDivider()
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(ruleName(id), style = MaterialTheme.typography.bodyMedium, modifier = Modifier.weight(1f))
                        Text(totalsLine(t), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                    // 规则下面再按应用拆开,一条规则管多个应用时能看出时间花在哪个应用上
                    targets.forEach { target ->
                        Row(
                            Modifier.fillMaxWidth().padding(start = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (target.key.isNotEmpty()) AppIcon(target.key, size = 20.dp)
                            Text(
                                target.name ?: stringResource(R.string.stats_unrecorded),
                                style = MaterialTheme.typography.bodySmall,
                                modifier = Modifier.weight(1f),
                            )
                            Text(totalsLine(target.totals), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                }
            }
        }

        Panel {
            Text(stringResource(R.string.stats_recent), style = MaterialTheme.typography.titleSmall)
            if (recent.isEmpty()) {
                Text(stringResource(R.string.stats_empty), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
            recent.forEachIndexed { i, s ->
                if (i > 0) HorizontalDivider()
                SessionRow(s, ruleName(s.ruleId), now)
            }
        }
    }
}

@Composable
private fun SessionRow(s: Session, ruleName: String, now: Long) {
    val minutes = maxOf(1, Math.round(usedMs(s, now) / 60_000.0).toInt())
    val content = when {
        s.mode == SessionMode.GOAL -> s.goalText.orEmpty()
        s.emergency == true -> stringResource(R.string.stats_emergency)
        else -> stringResource(R.string.mode_time)
    }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(Modifier.weight(1f)) {
            Text("$ruleName · $content", style = MaterialTheme.typography.bodyMedium)
            // 显示是哪个应用打开的;旧记录没有应用信息时不显示这一项
            val target = targetNameOf(s)
            val detail = listOfNotNull(target, formatDateTime(s.startedAt), formatMinutes(minutes)).joinToString(" · ")
            Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        Badge(statusLabel(s.status), statusTone(s.status))
    }
}

/** 一行汇总:次数和用时 */
@Composable
private fun totalsLine(t: Totals): String = stringResource(R.string.stats_row, t.count, formatMinutes(t.minutes))
