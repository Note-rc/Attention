package app.focusgate.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.focusgate.Graph
import app.focusgate.core.FinishAnswer
import app.focusgate.core.GuardRule
import app.focusgate.core.Session
import app.focusgate.core.SessionMode
import app.focusgate.core.TargetKind
import app.focusgate.core.usedMs
import app.focusgate.engine.CmdResult
import kotlinx.coroutines.launch

/**
 * 进行中的会话:显示还剩多少时间或当前目标,计划目标会话可以直接标记完成或放弃。
 * 时间控制会话只能看,不能提前改:离开应用或锁屏时计时会自动暂停,用完才拦截。
 *
 * rule: 会话所属规则
 * session: 进行中的会话
 * now: 当前时间(用于倒计时)
 * notify: 弹出提示
 */
@Composable
fun ActiveSessionCard(
    rule: GuardRule,
    session: Session,
    now: Long,
    notify: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val scope = rememberCoroutineScope()
    val away = session.leftAt != null
    // 离开后会话在宽限期结束时收场
    val awayLeftMs = session.leftAt?.let { it + rule.graceLeaveSec * 1000L - now }

    fun finish(answer: FinishAnswer, okMessage: String) {
        scope.launch {
            when (val r = Graph.engine.finish(rule.id, answer)) {
                is CmdResult.Ok -> notify(okMessage)
                is CmdResult.Fail -> notify(errorText(r))
            }
        }
    }

    Panel(modifier = modifier) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy((-8).dp)) {
                rule.targets.filter { it.kind == TargetKind.ANDROID }.take(3).forEach { AppIcon(it.value, size = 28.dp) }
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(rule.name, style = MaterialTheme.typography.titleMedium)
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Badge(if (session.mode == SessionMode.TIME) "时间控制" else "计划目标")
                    if (away) Badge("已暂停", Tone.WARN) else Badge("使用中", Tone.OK)
                }
            }
        }

        if (session.mode == SessionMode.TIME) {
            // 离开期间时间暂停,剩余时间停在离开那一刻
            val deadline = session.deadlineAt ?: now
            val remaining = deadline - (session.leftAt ?: now)
            HighlightBox {
                Text("剩余", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(formatCountdown(remaining), style = CountdownTextStyle, fontSize = 40.sp, color = MaterialTheme.colorScheme.onSurface)
            }
            val hint = if (awayLeftMs != null) {
                "现在不在「${rule.name}」的应用里,计时已暂停。${formatCountdown(awayLeftMs)} 内没回来,这次会话就结束。"
            } else {
                "离开应用或锁屏时计时会暂停。用完后" +
                    (if (rule.lockoutMin > 0) "锁定 ${formatMinutes(rule.lockoutMin)}。" else "拦截当次。")
            }
            Text(hint, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        } else {
            HighlightBox {
                Text("目标", style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(session.goalText.orEmpty(), style = MaterialTheme.typography.titleMedium)
            }
            val next = session.nextCheckInAt
            val status = when {
                awayLeftMs != null -> {
                    val pausedLeft = (next ?: session.leftAt!!) - session.leftAt!!
                    "现在不在「${rule.name}」的应用里,询问计时已暂停(还剩 ${formatCountdown(pausedLeft)})。" +
                        "${formatCountdown(awayLeftMs)} 内没回来,这次会话按放弃结束。"
                }
                session.awaitingAnswerSince != null -> "正在等你回答:完成了吗?"
                next != null -> "已使用 ${formatCountdown(usedMs(session, now))},下次询问 ${formatClock(next)}(还有 ${formatCountdown(next - now)})"
                else -> "已使用 ${formatCountdown(usedMs(session, now))}"
            }
            Text(status, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                Button(onClick = { finish(FinishAnswer.DONE, "已记为完成") }, modifier = Modifier.weight(1f).height(48.dp)) { Text("完成了") }
                OutlinedButton(onClick = { finish(FinishAnswer.GIVE_UP, "已放弃这个目标") }, modifier = Modifier.weight(1f).height(48.dp)) { Text("放弃") }
            }
        }
    }
}

/** 进行中会话里最醒目的一块(剩余时间 / 目标):浅主色底的圆角区域 */
@Composable
private fun HighlightBox(content: @Composable ColumnScope.() -> Unit) {
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(18.dp),
        color = MaterialTheme.colorScheme.primaryContainer.copy(alpha = 0.55f),
    ) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(2.dp), content = content)
    }
}
