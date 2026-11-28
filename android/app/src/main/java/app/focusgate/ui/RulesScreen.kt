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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.core.GuardRule
import app.focusgate.core.SessionStatus
import app.focusgate.core.TargetKind
import app.focusgate.core.effectiveView
import app.focusgate.data.AppState
import app.focusgate.engine.SaveRuleResult
import app.focusgate.platform.PermissionStatus
import app.focusgate.platform.Permissions
import kotlinx.coroutines.launch

/** 去掉待生效补丁的规则副本,用于撤销改动和切换开关 */
private fun GuardRule.base(): GuardRule = copy(pendingChange = null)

/**
 * 规则列表:每条规则一张卡片,可以启停、编辑、删除,放宽类改动在冷静期内显示倒计时并可撤销。
 *
 * state: 当前全部状态
 * now: 当前时间(用于倒计时)
 * permissions: 权限状态,无障碍没开时在顶部提示
 * onNew: 新建规则
 * onEdit: 编辑规则
 * notify: 弹出提示
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun RulesScreen(
    state: AppState,
    now: Long,
    permissions: PermissionStatus,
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
                is SaveRuleResult.Ok -> notify(
                    if (r.rule.pendingChange != null) {
                        "放宽类改动要等冷静期(${formatMinutes(state.settings.cooldownMin)})后才生效,期间仍按原规则守门"
                    } else {
                        okMessage
                    },
                )
                is SaveRuleResult.Fail -> notify(errorText(r.error, r.detail))
            }
        }
    }

    // 开关基于“叠加了待生效补丁后的当前值”,这样不会误改其他还在冷静期里的字段
    fun toggle(rule: GuardRule) {
        val view = effectiveView(rule).base()
        save(view.copy(enabled = !view.enabled), if (view.enabled) "已停用" else "已启用")
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        if (!permissions.accessibility) {
            item {
                ActionBanner(
                    text = "无障碍服务还没开启,守门暂时不会生效。",
                    action = "去开启",
                    tone = Tone.WARN,
                    onAction = { Permissions.open(context, Permissions.accessibilitySettings()) },
                )
            }
        }

        // 进行中的会话放在最上面:能看到还剩多少、当前目标,目标会话可以直接标记完成或放弃
        val liveSessions = rules.mapNotNull { rule ->
            state.runtime[rule.id]?.session?.takeIf { it.status == SessionStatus.ACTIVE }?.let { rule to it }
        }
        if (liveSessions.isNotEmpty()) {
            item(key = "live-title") { SectionTitle("进行中") }
            items(liveSessions, key = { "live-" + it.first.id }) { (rule, session) ->
                ActiveSessionCard(rule, session, now, notify)
            }
            item(key = "rules-title") { SectionTitle("全部规则") }
        }

        if (rules.isEmpty()) {
            item {
                Panel {
                    Box(Modifier.fillMaxWidth().padding(top = 8.dp), contentAlignment = Alignment.Center) { BrandMark(52.dp) }
                    Text("还没有守门规则", style = MaterialTheme.typography.titleMedium, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
                    Text(
                        "选一个想控制的应用,打开它时就会先停一下:限定时间,或者写下这次的目标。",
                        style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.fillMaxWidth(),
                        textAlign = TextAlign.Center,
                    )
                    PrimaryButton("添加第一条规则", onNew)
                }
            }
        }

        items(rules, key = { it.id }) { rule ->
            val pending = rule.pendingChange
            val runtime = state.runtime[rule.id]
            val live = runtime?.session?.status == SessionStatus.ACTIVE
            val lockedUntil = runtime?.lockedUntil?.takeIf { it > now }
            val view = effectiveView(rule)

            Panel {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(rule.name, style = MaterialTheme.typography.titleMedium)
                        FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Badge(modeLabel(rule.mode))
                            if (live) Badge("会话进行中", Tone.OK)
                            if (lockedUntil != null) Badge("锁定 ${formatCountdown(lockedUntil - now)}", Tone.DANGER)
                            if (!rule.enabled) Badge("已停用", Tone.WARN)
                            // 开关已经拨到关,但停用要等冷静期,这段时间规则仍在生效,必须让人一眼看出来
                            if (rule.enabled && pending?.patch?.enabled == false) {
                                Badge("仍在守门 · ${formatCountdown(pending.effectiveAt - now)} 后停用", Tone.WARN)
                            }
                        }
                    }
                    Switch(checked = view.enabled, onCheckedChange = { toggle(rule) }, colors = focusSwitchColors())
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

                if (pending != null) {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        val head = if (pending.patch.enabled == false && rule.enabled) {
                            "已申请停用。冷静期剩余 ${formatCountdown(pending.effectiveAt - now)},期间仍按原规则守门,到点后生效:"
                        } else {
                            "冷静期剩余 ${formatCountdown(pending.effectiveAt - now)},期间仍按原规则守门,到点后生效:"
                        }
                        Banner(head + "\n" + describePatch(pending.patch).joinToString("\n") { "· $it" }, Tone.WARN)
                        TextButton(onClick = { save(rule.base(), "已撤销待生效的改动") }) { Text("撤销这些改动") }
                    }
                }

                Row {
                    TextButton(onClick = { onEdit(rule) }) { Text("编辑") }
                    TextButton(onClick = { confirmDelete = rule }) { Text("删除", color = MaterialTheme.colorScheme.error) }
                }
            }
        }

        // 给右下角的添加按钮留出空间
        item { Spacer(Modifier.height(64.dp)) }
    }

    confirmDelete?.let { rule ->
        AlertDialog(
            onDismissRequest = { confirmDelete = null },
            title = { Text("删除「${rule.name}」?") },
            text = { Text("删除属于放宽改动,要等冷静期过后才会生效,期间可以撤销。") },
            confirmButton = {
                TextButton(onClick = {
                    confirmDelete = null
                    save(effectiveView(rule).base().copy(deleted = true), "已删除")
                }) { Text("删除", color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { confirmDelete = null }) { Text("取消") } },
        )
    }
}
