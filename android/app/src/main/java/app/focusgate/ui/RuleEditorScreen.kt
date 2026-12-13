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
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.Str
import app.focusgate.core.AWAY_CLOSE_GRACE_MIN
import app.focusgate.core.CHECKIN_OPTIONS_MIN
import app.focusgate.core.FocusJson
import app.focusgate.core.GuardRule
import app.focusgate.core.GuardTarget
import app.focusgate.core.RuleMode
import app.focusgate.core.Strictness
import app.focusgate.core.TargetKind
import app.focusgate.core.createDefaultRule
import app.focusgate.data.AppState
import app.focusgate.engine.AppClock
import app.focusgate.engine.SaveRuleResult
import app.focusgate.engine.ValidationError
import app.focusgate.engine.maxDurationChoices
import app.focusgate.engine.maxDurationOf
import app.focusgate.engine.optionsForMax
import kotlinx.coroutines.launch
import java.util.UUID

private val DURATION_POOL = listOf(1, 5, 10, 15, 20, 30, 45, 60, 90, 120)
private val LOCKOUT_POOL = listOf(0, 5, 10, 15, 30, 60, 120, 240)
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
        initial.copy(deleted = false)
    }

/**
 * 规则编辑页,保存后立即生效。默认只露出应用、守门方式和一项主参数(每次最长时长,
 * 计划目标则是回头看的间隔上限);名称、档位明细、休息、约束力度等收进默认折叠的「更多设置」。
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
    var expanded by rememberSaveable { mutableStateOf(false) }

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

    fun save() {
        if (busy) return
        val firstApp = draft.targets.firstOrNull { it.kind == TargetKind.ANDROID }
        if (firstApp == null) {
            error = Str.get(R.string.editor_need_app)
            return
        }
        // 名称收在「更多设置」里,留空就用第一个应用的名字,免得报错却看不到输入框
        val toSave = if (draft.name.isBlank()) draft.copy(name = (firstApp.label ?: firstApp.value).take(30)) else draft
        busy = true
        error = null
        scope.launch {
            when (val r = Graph.engine.saveRule(toSave)) {
                is SaveRuleResult.Ok -> {
                    notify(Str.get(R.string.common_saved))
                    onClose()
                }
                is SaveRuleResult.Fail -> {
                    error = errorText(r.error, r.detail)
                    // 应用相关的错误在主区域就能改;其余出在折叠项里,自动展开让用户看到
                    if (r.error != ValidationError.TARGET_DUPLICATE && r.error != ValidationError.TARGET_CONFLICT) expanded = true
                    busy = false
                }
            }
        }
    }

    Column(Modifier.fillMaxSize().imePadding()) {
        TopAppBar(
            title = { Text(stringResource(if (isNew) R.string.editor_title_add else R.string.editor_title_edit)) },
            navigationIcon = { IconButton(onClick = onClose) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.common_back)) } },
            colors = TopAppBarDefaults.topAppBarColors(containerColor = Color.Transparent),
        )

        Column(
            Modifier.weight(1f).fillMaxWidth().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(20.dp),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle(stringResource(R.string.editor_apps))
                val apps = draft.targets.filter { it.kind == TargetKind.ANDROID }
                if (apps.isEmpty()) {
                    Text(stringResource(R.string.editor_no_apps), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                apps.forEach { target ->
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        AppIcon(target.value, size = 36.dp)
                        Column(Modifier.weight(1f)) {
                            Text(target.label ?: target.value, style = MaterialTheme.typography.bodyLarge)
                            Text(target.value, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                        IconButton(onClick = { draft = draft.copy(targets = draft.targets - target) }) {
                            Icon(Icons.Default.Close, contentDescription = stringResource(R.string.editor_remove_aria, target.label ?: target.value))
                        }
                    }
                }
                OutlinedButton(onClick = { picking = true }) { Text(stringResource(if (apps.isEmpty()) R.string.editor_pick_apps else R.string.editor_adjust_apps)) }
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                SectionTitle(stringResource(R.string.editor_mode))
                ChipChoice(listOf(RuleMode.TIME, RuleMode.GOAL, RuleMode.ASK), draft.mode, { modeLabel(it) }, { draft = draft.copy(mode = it) })
                Text(
                    stringResource(
                        when (draft.mode) {
                            RuleMode.TIME -> R.string.editor_mode_hint_time
                            RuleMode.GOAL -> R.string.editor_mode_hint_goal
                            RuleMode.ASK -> R.string.editor_mode_hint_ask
                        },
                    ),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }

            // 主参数只露一项:时间控制 / 每次询问看单次最长,计划目标看回头看的间隔上限
            if (draft.mode == RuleMode.GOAL) {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle(stringResource(R.string.editor_interval_cap))
                    ChipChoice(
                        union(CHECKIN_OPTIONS_MIN, listOf(draft.checkInIntervalMin)),
                        draft.checkInIntervalMin,
                        { formatMinutes(it) },
                        { draft = draft.copy(checkInIntervalMin = it) },
                    )
                }
            } else {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle(stringResource(R.string.editor_max_duration))
                    ChipChoice(
                        maxDurationChoices(draft.durationOptionsMin),
                        maxDurationOf(draft.durationOptionsMin),
                        { formatMinutes(it) },
                        { max ->
                            val plan = optionsForMax(max, draft.defaultDurationMin)
                            draft = draft.copy(durationOptionsMin = plan.options, defaultDurationMin = plan.defaultMin)
                        },
                    )
                }
            }

            ExpandableSection(stringResource(R.string.editor_more), expanded, { expanded = !expanded }) {
                OutlinedTextField(
                    value = draft.name,
                    onValueChange = { if (it.length <= 30) draft = draft.copy(name = it) },
                    label = { Text(stringResource(R.string.editor_name)) },
                    placeholder = { Text(stringResource(R.string.editor_name_placeholder)) },
                    singleLine = true,
                    shape = RoundedCornerShape(16.dp),
                    colors = focusFieldColors(),
                    modifier = Modifier.fillMaxWidth(),
                )

                if (draft.mode != RuleMode.GOAL) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SectionTitle(stringResource(R.string.editor_durations))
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
                        SectionTitle(stringResource(R.string.editor_default_sel))
                        ChipChoice(draft.durationOptionsMin.sorted(), draft.defaultDurationMin, { formatMinutes(it) }, { draft = draft.copy(defaultDurationMin = it) })
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SectionTitle(stringResource(R.string.editor_lock_after))
                        ChipChoice(
                            union(LOCKOUT_POOL, listOf(draft.lockoutMin)),
                            draft.lockoutMin,
                            { if (it == 0) Str.get(R.string.editor_no_lock) else formatMinutes(it) },
                            { draft = draft.copy(lockoutMin = it) },
                        )
                    }
                }

                // 计划目标的间隔上限已经在主区域,这里只有每次询问才需要
                if (draft.mode == RuleMode.ASK) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SectionTitle(stringResource(R.string.editor_interval_cap))
                        ChipChoice(
                            union(CHECKIN_OPTIONS_MIN, listOf(draft.checkInIntervalMin)),
                            draft.checkInIntervalMin,
                            { formatMinutes(it) },
                            { draft = draft.copy(checkInIntervalMin = it) },
                        )
                    }
                }

                if (draft.mode != RuleMode.TIME) {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        SectionTitle(stringResource(R.string.editor_escalate_after))
                        ChipChoice(
                            union(NOT_DONE_POOL, listOf(draft.maxNotDoneCount)),
                            draft.maxNotDoneCount,
                            { Str.get(R.string.fmt_times, it) },
                            { draft = draft.copy(maxNotDoneCount = it) },
                        )
                        Text(stringResource(R.string.editor_escalate_hint), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                    }
                }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle(stringResource(R.string.editor_keep_session))
                    val graceHint = stringResource(
                        when (draft.mode) {
                            RuleMode.TIME -> R.string.editor_grace_time
                            RuleMode.GOAL -> R.string.editor_grace_goal
                            RuleMode.ASK -> R.string.editor_grace_ask
                        },
                        AWAY_CLOSE_GRACE_MIN,
                    )
                    Text(graceHint, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    SectionTitle(stringResource(R.string.editor_bypass))
                    ChipChoice(listOf(Strictness.NONE, Strictness.FRICTION, Strictness.RELAXED), draft.strictness, { strictnessLabel(it) }, { draft = draft.copy(strictness = it) })
                    Text(strictnessHint(draft.strictness), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
        }

        // 底栏固定在屏幕下方,错误提示放在这里,页面再长也能看到
        Surface(color = MaterialTheme.colorScheme.surface) {
            HorizontalDivider()
            Column(Modifier.fillMaxWidth().padding(16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                error?.let { Banner(it, Tone.DANGER) }
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    OutlinedButton(onClick = onClose, modifier = Modifier.weight(1f)) { Text(stringResource(R.string.common_cancel)) }
                    PrimaryButton(stringResource(R.string.common_save), ::save, modifier = Modifier.weight(2f), enabled = !busy)
                }
            }
        }
    }
}
