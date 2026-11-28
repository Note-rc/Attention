package app.focusgate.ui

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.Str
import app.focusgate.core.GuardRule
import app.focusgate.core.SessionStatus
import app.focusgate.core.TargetKind
import app.focusgate.data.AppState
import app.focusgate.engine.SaveRuleResult
import app.focusgate.platform.AccessibilityHealth
import app.focusgate.platform.Permissions
import kotlinx.coroutines.launch

/**
 * 规则列表:每条规则一张卡片,可以启停、编辑、删除,改动立即生效。
 *
 * state: 当前全部状态
 * now: 当前时间(用于倒计时)
 * accessibility: 无障碍服务的运行状态,没开启或已停摆时在顶部提示
 * onNew: 新建规则
 * onEdit: 编辑规则
 * notify: 弹出提示
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RulesScreen(
    state: AppState,
    now: Long,
    accessibility: AccessibilityHealth,
    onNew: () -> Unit,
    onEdit: (GuardRule) -> Unit,
    notify: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val rules = state.rules.filter { !it.deleted }
    var confirmDelete by remember { mutableStateOf<GuardRule?>(null) }

    fun save(draft: GuardRule, okMessage: String) {
        scope.launch {
            when (val r = Graph.engine.saveRule(draft)) {
                is SaveRuleResult.Ok -> notify(okMessage)
                is SaveRuleResult.Fail -> notify(errorText(r.error, r.detail))
            }
        }
    }

    fun toggle(rule: GuardRule) {
        save(rule.copy(enabled = !rule.enabled), Str.get(if (rule.enabled) R.string.rules_badge_disabled else R.string.rules_enabled))
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        when (accessibility) {
            AccessibilityHealth.OFF -> item {
                ActionBanner(
                    text = stringResource(R.string.rules_a11y_off),
                    action = stringResource(R.string.rules_a11y_off_action),
                    tone = Tone.WARN,
                    onAction = { Permissions.open(context, Permissions.accessibilitySettings()) },
                )
            }
            // 开关开着但服务已被系统中断,和没开启一样不会守门,而且设置页里看不出来
            AccessibilityHealth.STALLED -> item {
                ActionBanner(
                    text = stringResource(R.string.rules_a11y_stalled),
                    action = stringResource(R.string.rules_a11y_stalled_action),
                    tone = Tone.DANGER,
                    onAction = { Permissions.open(context, Permissions.accessibilitySettings()) },
                )
            }
            AccessibilityHealth.RUNNING, AccessibilityHealth.STARTING -> Unit
        }

        // 进行中的会话放在最上面:能看到还剩多少、当前目标,目标会话可以直接标记完成或放弃
        val liveSessions = rules.mapNotNull { rule ->
            state.runtime[rule.id]?.session?.takeIf { it.status == SessionStatus.ACTIVE }?.let { rule to it }
        }
        if (liveSessions.isNotEmpty()) {
            item(key = "live-title") { SectionTitle(stringResource(R.string.rules_live_title)) }
            items(liveSessions, key = { "live-" + it.first.id }) { (rule, session) ->
                ActiveSessionCard(rule, session, now, notify)
            }
            item(key = "rules-title") { SectionTitle(stringResource(R.string.rules_all_title)) }
        }

        if (rules.isEmpty()) {
            item {
                Panel {
                    Box(Modifier.fillMaxWidth().padding(top = 8.dp), contentAlignment = Alignment.Center) { BrandMark(52.dp) }
                    Text(stringResource(R.string.rules_empty_title), style = MaterialTheme.typography.titleMedium, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
                    Text(
                        stringResource(R.string.rules_empty_body),
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.fillMaxWidth(),
                        textAlign = TextAlign.Center,
                    )
                    PrimaryButton(stringResource(R.string.rules_add_first), onNew)
                }
            }
        }

        items(rules, key = { it.id }) { rule ->
            val runtime = state.runtime[rule.id]
            val live = runtime?.session?.status == SessionStatus.ACTIVE
            val lockedUntil = runtime?.lockedUntil?.takeIf { it > now }

            Panel {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(rule.name, style = MaterialTheme.typography.titleMedium)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Badge(modeLabel(rule.mode))
                            if (live) Badge(stringResource(R.string.rules_badge_live), Tone.OK)
                            if (lockedUntil != null) Badge(stringResource(R.string.rules_badge_locked, formatCountdown(lockedUntil - now)), Tone.DANGER)
                            if (!rule.enabled) Badge(stringResource(R.string.rules_badge_disabled), Tone.WARN)
                        }
                    }
                    Switch(checked = rule.enabled, onCheckedChange = { toggle(rule) }, colors = focusSwitchColors())
                }

                FlowRow(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    rule.targets.filter { it.kind == TargetKind.ANDROID }.forEach { target ->
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            AppIcon(target.value, size = 24.dp)
                            Text(target.label ?: target.value, style = MaterialTheme.typography.bodyMedium)
                        }
                    }
                }

                Text(ruleSummary(rule), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

                Row {
                    TextButton(onClick = { onEdit(rule) }) { Text(stringResource(R.string.common_edit)) }
                    TextButton(onClick = { confirmDelete = rule }) { Text(stringResource(R.string.common_delete), color = MaterialTheme.colorScheme.error) }
                }
            }
        }

        // 给右下角的添加按钮留出空间
        item { Spacer(Modifier.height(64.dp)) }
    }

    confirmDelete?.let { rule ->
        AlertDialog(
            onDismissRequest = { confirmDelete = null },
            title = { Text(stringResource(R.string.rules_delete_title, rule.name)) },
            text = { Text(stringResource(R.string.rules_delete_body)) },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = null
                    save(rule.copy(deleted = true), Str.get(R.string.rules_deleted))
                }) { Text(stringResource(R.string.common_delete), color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text(stringResource(R.string.common_cancel)) } },
        )
    }
}
