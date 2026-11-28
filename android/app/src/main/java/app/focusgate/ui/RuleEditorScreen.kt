package app.focusgate.ui

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.core.CHECKIN_OPTIONS_MIN
import app.focusgate.core.FocusJson
import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.RuleEditContext
import app.focusgate.core.RuleMode
import app.focusgate.core.Strictness
import app.focusgate.core.TargetKind
import app.focusgate.core.createDefaultRule
import app.focusgate.core.effectiveView
import app.focusgate.core.planRuleEdit
import app.focusgate.data.AppState
import app.focusgate.engine.AppClock
import app.focusgate.engine.SaveRuleResult
import kotlinx.coroutines.launch
import java.util.UUID

private val DURATION_POOL = listOf(1, 5, 10, 15, 20, 30, 45, 60, 90, 120)
private val LOCKOUT_POOL = listOf(0, 5, 10, 15, 30, 60, 120, 240)
private val GRACE_POOL = listOf(0, 15, 30, 60, 120, 300, 600, 1800)
private val NOT_DONE_POOL = listOf(1, 2, 3, 4, 5, 6, 8, 10)

private fun union(pool: List<Int>, extra: List<Int>): List<Int> = (pool + extra).distinct().sorted()

/** 草稿随界面重建(旋转屏幕等)保存下来,转成 JSON 字符串存进 Bundle */
private val DraftSaver: Saver<GuardRule, String> = Saver(
    save = { FocusJson.encodeToString(GuardRule.serializer(), it) },
    restore = { FocusJson.decodeFromString(GuardRule.serializer(), it) },
)

private fun initialDraft(initial: GuardRule?, state: AppState): GuardRule =
    if (initial == null) {
        createDefaultRule(UUID.randomUUID().toString(), state.deviceId, AppClock.now()).copy(name = "")
    } else {
        // 编辑的起点是“叠加了待生效补丁后”的样子,这样不会把还在冷静期里的改动当成撤销
        effectiveView(initial).copy(pendingChange = null, deleted = false)
    }

/**
 * 规则编辑页:名称、应用、守门方式、各项参数。放宽类的改动保存后要等冷静期才生效,页面里实时预览哪些会延后。
 *
 * initial: 要编辑的规则,新建时为空
 * state: 当前全部状态
 * onClose: 关闭编辑页
 * notify: 弹出提示
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RuleEditorScreen(initial: GuardRule?, state: AppState, onClose: () -> Unit, notify: (String) -> Unit) {
    val isNew = initial == null
    val scope = rememberCoroutineScope()
    var draft by rememberSaveable(stateSaver = DraftSaver) { mutableStateOf(initialDraft(initial, state)) }
    var picking by rememberSaveable { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var busy by remember { mutableStateOf(false) }

    if (picking) {
        val owned = state.rules
            .filter { !it.deleted && it.id != draft.id }
            .flatMap { rule -> rule.targets.filter { it.kind == TargetKind.ANDROID }.map { it.value to rule.name } }
            .toMap()
        AppPickerScreen(
            initial = draft.targets.filter { it.kind == TargetKind.ANDROID }.map { it.value },
            ownedByOthers = owned,
            onCancel = { picking = false },
            onDone = { selected, labels ->
                val kept = draft.targets.filter { it.kind != TargetKind.ANDROID || it.value in selected }
                val have = draft.targets.map { it.value }.toSet()
                val added = selected.filter { it !in have }.map {
                    GuardTarget(kind = TargetKind.ANDROID, value = it, label = labels[it] ?: it, addedAt = AppClock.now())
                }
                // 新建规则时,名称留空就用第一个应用的名字
                val autoName = if (draft.name.isBlank() && added.isNotEmpty()) added.first().label.orEmpty() else draft.name
                draft = draft.copy(targets = kept + added, name = autoName)
                error = null
                picking = false
            },
        )
        return
    }

    BackHandler(onBack = onClose)

    val cooldownMin = state.settings.cooldownMin
    val current = state.rules.firstOrNull { it.id == draft.id }
    // 预览这次修改里哪些会延后生效
    val delayed = remember(draft, current, cooldownMin) {
        if (current == null) {
            emptyList()
        } else {
            val planned = planRuleEdit(current, draft, AppClock.now(), RuleEditContext(state.deviceId, cooldownMin))
            planned.pendingChange?.let { describePatch(it.patch) }.orEmpty()
        }
    }

    fun save() {
        if (busy) return
        if (draft.targets.none { it.kind == TargetKind.ANDROID }) {
            error = "至少选择一个应用"
            return
        }
        busy = true
        error = null
        scope.launch {
            when (val r = Graph.engine.saveRule(draft)) {
                is SaveRuleResult.Ok -> {
                    notify(if (r.rule.pendingChange != null) "已保存,部分改动将在 ${formatMinutes(cooldownMin)} 后生效" else "已保存")
                    onClose()
                }
                is SaveRuleResult.Fail -> {
                    error = errorText(r.error, r.detail)
                    busy = false
                }
            }
        }
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        TopAppBar(
            title = { Text(if (isNew) "添加规则" else "编辑规则") },
            navigationIcon = { IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "返回") } },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
        )

        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            OutlinedTextField(
                value = draft.name,
                onValueChange = { if (it.length <= 30) draft = draft.copy(name = it) },
                label = { Text("规则名称") },
                placeholder = { Text("例如:短视频") },
                singleLine = true,
                shape = RoundedCornerShape(16.dp),
                colors = focusFieldColors(),
                modifier = Modifier.fillMaxWidth(),
            )

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("要守门的应用")
                val apps = draft.targets.filter { it.kind == TargetKind.ANDROID }
                if (apps.isEmpty()) {
                    Text("还没有选择应用", style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                apps.forEach { target ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        AppIcon(target.value, size = 36.dp)
                        Column(Modifier.weight(1f)) {
                            Text(target.label ?: target.value, style = MaterialTheme.typography.bodyLarge)
                            Text(target.value, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        IconButton(onClick = { draft = draft.copy(targets = draft.targets - target) }) {
                            Icon(Icons.Default.Close, contentDescription = "移除 ${target.label ?: target.value}")
                        }
                    }
                }
                OutlinedButton(onClick = { picking = true }) { Text(if (apps.isEmpty()) "选择应用" else "添加或调整应用") }
                if (!isNew) {
                    Text("移除应用属于放宽改动,要等冷静期过后才生效。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("守门方式")
                ChipChoice(listOf(RuleMode.TIME, RuleMode.GOAL, RuleMode.ASK), draft.mode, { modeLabel(it) }, { draft = draft.copy(mode = it) })
                Text(
                    when (draft.mode) {
                        RuleMode.TIME -> "打开时选一个时长,时间一到就拦截。"
                        RuleMode.GOAL -> "打开时写下本次目标,之后定时问你完成了没有。"
                        RuleMode.ASK -> "每次打开时让你自己选:限时,或者写目标。"
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            if (draft.mode != RuleMode.GOAL) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle("可选时长(最大值就是单次上限)")
                    ChipMulti(
                        options = union(DURATION_POOL, draft.durationOptionsMin),
                        selected = draft.durationOptionsMin.toSet(),
                        label = { formatMinutes(it) },
                        onToggle = { m ->
                            val has = m in draft.durationOptionsMin
                            val next = (if (has) draft.durationOptionsMin - m else draft.durationOptionsMin + m).sorted()
                            // 至少保留一个档位;默认时长被去掉时落到最大档
                            if (next.isNotEmpty()) {
                                draft = draft.copy(
                                    durationOptionsMin = next,
                                    defaultDurationMin = if (draft.defaultDurationMin in next) draft.defaultDurationMin else next.last(),
                                )
                            }
                        },
                    )
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle("默认选中")
                    ChipChoice(draft.durationOptionsMin.sorted(), draft.defaultDurationMin, { formatMinutes(it) }, { draft = draft.copy(defaultDurationMin = it) })
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle("超时后锁定")
                    ChipChoice(
                        union(LOCKOUT_POOL, listOf(draft.lockoutMin)),
                        draft.lockoutMin,
                        { if (it == 0) "不锁定,只拦截当次" else formatMinutes(it) },
                        { draft = draft.copy(lockoutMin = it) },
                    )
                }
            }

            if (draft.mode != RuleMode.TIME) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle("询问间隔上限(打开时只能选不超过它的档位)")
                    ChipChoice(
                        union(CHECKIN_OPTIONS_MIN, listOf(draft.checkInIntervalMin)),
                        draft.checkInIntervalMin,
                        { formatMinutes(it) },
                        { draft = draft.copy(checkInIntervalMin = it) },
                    )
                }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle("连续回答“还没”几次后升级提醒")
                    ChipChoice(
                        union(NOT_DONE_POOL, listOf(draft.maxNotDoneCount)),
                        draft.maxNotDoneCount,
                        { "$it 次" },
                        { draft = draft.copy(maxNotDoneCount = it) },
                    )
                    Text("升级后会建议你离开,并把询问间隔减半。", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("离开应用后会话保留")
                ChipChoice(
                    union(GRACE_POOL, listOf(draft.graceLeaveSec)),
                    draft.graceLeaveSec,
                    { if (it == 0) "立即结束" else formatSeconds(it) },
                    { draft = draft.copy(graceLeaveSec = it) },
                )
                val graceHint = when (draft.mode) {
                    RuleMode.TIME -> "时间控制只算实际使用的时间:切到别的应用或锁屏期间计时暂停,切回来接着算。超过这个时间没回来,会话就结束(不锁定)。"
                    RuleMode.GOAL -> "询问也只按实际使用的时间算:切到别的应用或锁屏期间暂停,切回来接着算。超过这个时间没回来,会话按放弃结束。"
                    RuleMode.ASK -> "只算实际使用的时间:切到别的应用或锁屏期间计时暂停(时间控制的倒计时、计划目标的询问),切回来接着算。超过这个时间没回来,会话就结束。"
                }
                Text(graceHint, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle("锁定期内能不能绕过")
                ChipChoice(listOf(Strictness.NONE, Strictness.FRICTION, Strictness.RELAXED), draft.strictness, { strictnessLabel(it) }, { draft = draft.copy(strictness = it) })
                Text(strictnessHint(draft.strictness), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
            }

            if (delayed.isNotEmpty()) {
                Banner("延后生效的改动:\n" + delayed.joinToString("\n") { "· $it" }, Tone.WARN)
            }
        }

        // 底栏固定在屏幕下方,错误提示放在这里,页面再长也能看到
        Surface(color = MaterialTheme.colorScheme.surface) {
            HorizontalDivider()
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                if (delayed.isNotEmpty()) Banner("有 ${delayed.size} 项改动要等冷静期(${formatMinutes(cooldownMin)})后才生效", Tone.WARN)
                error?.let { Banner(it, Tone.DANGER) }
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = onClose, modifier = Modifier.weight(1f)) { Text("取消") }
                    PrimaryButton("保存", ::save, modifier = Modifier.weight(2f), enabled = !busy)
                }
            }
        }
    }
}
