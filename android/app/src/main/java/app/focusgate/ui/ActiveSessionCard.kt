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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.core.AWAY_CLOSE_GRACE_MS
import app.focusgate.core.FinishAnswer
import app.focusgate.core.GuardRule
import app.focusgate.core.Session
import app.focusgate.core.TargetKind
import app.focusgate.core.usedMs
import app.focusgate.engine.CmdResult
import kotlinx.coroutines.launch

/**
 * 进行中的会话:显示当前目标和下一次回头看的时间,可以直接标记完成或放下。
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
    // 回到桌面或熄屏、锁屏时,离开满 AWAY_CLOSE_GRACE_MS 没回来会话就结束;切到别的应用(后台)没有这个倒计时
    val closedLeftMs = session.closedAt?.let { maxOf(0L, it + AWAY_CLOSE_GRACE_MS - now) }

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
                    if (away) Badge(stringResource(R.string.session_paused), Tone.WARN) else Badge(stringResource(R.string.session_in_use), Tone.OK)
                }
            }
        }

        HighlightBox {
            Text(stringResource(R.string.session_goal_label), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Text(session.goalText, style = MaterialTheme.typography.titleMedium)
        }
        val next = session.nextCheckInAt
        val status = when {
            away -> {
                val pausedLeft = next - session.leftAt!!
                if (closedLeftMs != null) {
                    stringResource(R.string.session_closed_goal, rule.name, formatCountdown(pausedLeft), formatCountdown(closedLeftMs))
                } else {
                    stringResource(R.string.session_away_goal, rule.name, formatCountdown(pausedLeft))
                }
            }
            session.awaitingAnswerSince != null -> stringResource(R.string.session_awaiting)
            else -> stringResource(R.string.session_next_check, formatCountdown(usedMs(session, now)), formatClock(next), formatCountdown(next - now))
        }
        Text(status, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            val doneMessage = stringResource(R.string.session_marked_done)
            val giveUpMessage = stringResource(R.string.session_gave_up)
            Button(onClick = { finish(FinishAnswer.DONE, doneMessage) }, modifier = Modifier.weight(1f).height(48.dp)) { Text(stringResource(R.string.common_done)) }
            OutlinedButton(onClick = { finish(FinishAnswer.GIVE_UP, giveUpMessage) }, modifier = Modifier.weight(1f).height(48.dp)) { Text(stringResource(R.string.common_give_up)) }
        }
    }
}

/** 进行中会话里最醒目的一块(目标):浅主色底的圆角区域 */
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
