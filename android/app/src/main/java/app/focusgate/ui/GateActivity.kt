package app.focusgate.ui

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.activity.addCallback
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.Str
import app.focusgate.core.RuleMode
import app.focusgate.core.SessionStatus
import app.focusgate.engine.CmdResult
import app.focusgate.engine.GateInfo
import app.focusgate.engine.GateOpenResult
import kotlinx.coroutines.launch

/** 界面状态:加载中,或需要用户做选择 */
private sealed interface GateUi {
    data object Loading : GateUi
    data class Ready(val info: GateInfo, val ended: SessionStatus?) : GateUi
}

/**
 * 守门页:受控应用打开时盖在它上方,让用户选择时间控制或写下计划目标。
 * 开始后关闭自己,下面的目标应用自然回到前台;返回键和“返回桌面”按钮都回桌面,
 * 绝不能让用户不经选择就看到目标应用。
 */
class GateActivity : ComponentActivity() {
    private var ruleId: String = ""
    private var ui by mutableStateOf<GateUi>(GateUi.Loading)
    private var packageName0: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        onBackPressedDispatcher.addCallback(this) { leave() }
        handleIntent(intent)
        setContent {
            FocusTheme {
                GateScreen(
                    ui = ui,
                    onStartTime = { minutes -> start { Graph.engine.startTime(ruleId, minutes, packageName0.ifEmpty { null }) } },
                    onStartGoal = { goal, interval -> start { Graph.engine.startGoal(ruleId, goal, interval, packageName0.ifEmpty { null }) } },
                    onLeave = ::leave,
                )
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onStart() {
        super.onStart()
        visibleRuleId = ruleId
    }

    override fun onStop() {
        super.onStop()
        if (visibleRuleId == ruleId) visibleRuleId = null
        // 用户切走时不留着守门页,下次打开目标应用时重新判断。
        // 已经在关闭(比如把位置让给同一任务里的拦截页)就不要连任务一起删掉
        if (!isFinishing && !isChangingConfigurations) finishAndRemoveTask()
    }

    private fun handleIntent(intent: Intent) {
        ruleId = intent.getStringExtra(EXTRA_RULE_ID).orEmpty()
        packageName0 = intent.getStringExtra(EXTRA_PACKAGE).orEmpty()
        val ended = intent.getStringExtra(EXTRA_ENDED)?.let { runCatching { SessionStatus.valueOf(it) }.getOrNull() }
        visibleRuleId = ruleId
        error = null
        ui = GateUi.Loading
        lifecycleScope.launch {
            when (val r = Graph.engine.gateOpen(ruleId, packageName0)) {
                is GateOpenResult.Gate -> ui = GateUi.Ready(r.info, ended)
                is GateOpenResult.Block -> {
                    startActivity(
                        Intent(this@GateActivity, BlockedActivity::class.java)
                            .putExtra(BlockedActivity.EXTRA_RULE_ID, ruleId)
                            .putExtra(BlockedActivity.EXTRA_PACKAGE, packageName0),
                    )
                    // 拦截页和守门页同属一个任务,只关自己,不能把任务连带删掉
                    finish()
                }
                GateOpenResult.Allow, GateOpenResult.None -> finishAndRemoveTask()
            }
        }
    }

    private var error by mutableStateOf<String?>(null)

    private fun start(block: suspend () -> CmdResult) {
        lifecycleScope.launch {
            when (val r = block()) {
                is CmdResult.Ok -> finishAndRemoveTask()
                is CmdResult.Fail -> {
                    // 会话已经存在等情况下不需要提示,直接放行
                    if (r.error == "session_active") finishAndRemoveTask() else error = errorText(r)
                }
            }
        }
    }

    private fun leave() {
        Graph.platform.goHome()
        finishAndRemoveTask()
    }

    @Composable
    private fun GateScreen(
        ui: GateUi,
        onStartTime: (Int) -> Unit,
        onStartGoal: (String, Int) -> Unit,
        onLeave: () -> Unit,
    ) {
        Column(
            modifier = Modifier.fillMaxSize().systemBarsPadding().imePadding().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.Center,
        ) {
            when (ui) {
                GateUi.Loading -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
                    CircularProgressIndicator()
                }
                is GateUi.Ready -> key(ruleId) { ReadyCard(ui, onStartTime, onStartGoal, onLeave) }
            }
        }
    }

    @Composable
    private fun ReadyCard(ready: GateUi.Ready, onStartTime: (Int) -> Unit, onStartGoal: (String, Int) -> Unit, onLeave: () -> Unit) {
        val info = ready.info
        var tab by remember { mutableStateOf(if (info.mode == RuleMode.GOAL) 1 else 0) }
        var duration by remember { mutableStateOf(info.defaultDurationMin) }
        var interval by remember { mutableStateOf(info.defaultCheckInMin.coerceAtMost(info.checkInOptionsMin.last())) }
        var goal by remember { mutableStateOf("") }
        val goalLength = goal.trim().let { it.codePointCount(0, it.length) }

        HeroCard {
            BrandMark(48.dp)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Badge(info.ruleName)
                Text(stringResource(R.string.gate_title, info.targetLabel), style = MaterialTheme.typography.headlineSmall)
                Text(
                    stringResource(R.string.gate_today, info.todayCount, info.todayMinutes),
                    style = MaterialTheme.typography.bodyMedium,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
            if (ready.ended == SessionStatus.ENDED) Banner(stringResource(R.string.gate_ended))

            if (info.mode == RuleMode.ASK) {
                SegmentedControl(listOf(0, 1), tab, { Str.get(if (it == 0) R.string.mode_time else R.string.mode_goal) }, { tab = it })
            }

            if (tab == 0) {
                LabeledRow(stringResource(R.string.gate_how_long)) {
                    ChipChoice(info.durationOptionsMin, duration, { formatMinutes(it) }, { duration = it })
                }
                Text(stringResource(R.string.gate_time_note), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                PrimaryButton(stringResource(R.string.gate_start_timed, formatMinutes(duration)), { onStartTime(duration) })
            } else {
                OutlinedTextField(
                    value = goal,
                    onValueChange = { goal = it },
                    label = { Text(stringResource(R.string.gate_goal_label)) },
                    placeholder = { Text(stringResource(R.string.gate_goal_placeholder)) },
                    supportingText = { Text(stringResource(R.string.gate_goal_hint, info.goalMinLength, goalLength)) },
                    modifier = Modifier.fillMaxWidth(),
                    minLines = 2,
                    shape = RoundedCornerShape(16.dp),
                    colors = focusFieldColors(),
                )
                LabeledRow(stringResource(R.string.gate_interval_q)) {
                    ChipChoice(info.checkInOptionsMin, interval, { formatMinutes(it) }, { interval = it })
                }
                PrimaryButton(stringResource(R.string.gate_start), { onStartGoal(goal, interval) }, enabled = goalLength >= info.goalMinLength)
            }

            error?.let { Banner(it, Tone.DANGER) }
            TextButton(
                onClick = onLeave,
                modifier = Modifier.fillMaxWidth(),
                colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.onSurfaceVariant),
            ) { Text(stringResource(R.string.gate_leave)) }
        }
    }

    companion object {
        const val EXTRA_RULE_ID = "ruleId"
        const val EXTRA_PACKAGE = "package"
        const val EXTRA_ENDED = "ended"

        /** 当前正在显示的守门页对应的规则,用于避免重复拉起 */
        @Volatile
        var visibleRuleId: String? = null
    }
}
