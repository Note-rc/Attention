package app.focusgate.ui

import android.content.Intent
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.addCallback
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.systemBarsPadding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.lifecycleScope
import app.focusgate.Graph
import app.focusgate.R
import app.focusgate.core.SessionMode
import app.focusgate.core.Strictness
import app.focusgate.engine.AppClock
import app.focusgate.engine.BlockedInfo
import app.focusgate.engine.CmdResult
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** 摩擦解锁:点击后必须等这么多秒才能确认 */
private const val FRICTION_SECONDS = 10

/**
 * 拦截页:时间用完、或锁定期内再次打开受控应用时盖在它上方。
 * 返回键回桌面;满足条件时提供紧急解锁(次数和确认方式由规则的绕过强度决定)。
 */
class BlockedActivity : ComponentActivity() {
    private var ruleId = ""
    private var packageName0 = ""
    private var info by mutableStateOf<BlockedInfo?>(null)
    private var loaded by mutableStateOf(false)
    private var error by mutableStateOf<String?>(null)

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        onBackPressedDispatcher.addCallback(this) { leave() }
        handleIntent(intent)
        setContent { FocusTheme { Screen() } }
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
        // 已经在关闭(比如把位置让给同一任务里的守门页)就不要连任务一起删掉
        if (!isFinishing && !isChangingConfigurations) finishAndRemoveTask()
    }

    private fun handleIntent(intent: Intent) {
        ruleId = intent.getStringExtra(EXTRA_RULE_ID).orEmpty()
        packageName0 = intent.getStringExtra(EXTRA_PACKAGE).orEmpty()
        visibleRuleId = ruleId
        info = null
        loaded = false
        error = null
        load()
    }

    private fun load() {
        lifecycleScope.launch {
            info = Graph.engine.blockedInfo(ruleId)
            loaded = true
        }
    }

    private fun leave() {
        Graph.platform.goHome()
        finishAndRemoveTask()
    }

    /** 锁定已结束:转到守门页重新设定 */
    private fun retry() {
        startActivity(
            Intent(this, GateActivity::class.java)
                .putExtra(GateActivity.EXTRA_RULE_ID, ruleId)
                .putExtra(GateActivity.EXTRA_PACKAGE, packageName0),
        )
        // 守门页和拦截页同属一个任务,只关自己,不能把任务连带删掉
        finish()
    }

    private fun unlock() {
        lifecycleScope.launch {
            when (val r = Graph.engine.emergencyUnlock(ruleId, packageName0.ifEmpty { null })) {
                is CmdResult.Ok -> finishAndRemoveTask()
                is CmdResult.Fail -> {
                    error = errorText(r)
                    load()
                }
            }
        }
    }

    @Composable
    private fun Screen() {
        var now by remember { mutableLongStateOf(AppClock.now()) }
        LaunchedEffect(Unit) {
            while (true) {
                now = AppClock.now()
                delay(500)
            }
        }
        val current = info
        // 锁定结束的那一刻重新取一次信息,界面随之切换到“可以重新开始”
        val lockedUntil = current?.lockedUntil
        LaunchedEffect(lockedUntil, lockedUntil != null && now >= lockedUntil) {
            if (lockedUntil != null && now >= lockedUntil) load()
        }

        Column(
            modifier = Modifier.fillMaxSize().systemBarsPadding().verticalScroll(rememberScrollState()).padding(20.dp),
            verticalArrangement = Arrangement.Center,
        ) {
            when {
                !loaded -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) { CircularProgressIndicator() }
                current == null -> HeroCard {
                    BrandMark(48.dp)
                    Text(stringResource(R.string.blocked_rule_gone), style = MaterialTheme.typography.headlineSmall)
                    PrimaryButton(stringResource(R.string.blocked_home), ::leave)
                }
                else -> key(ruleId) { Content(current, now) }
            }
        }
    }

    @Composable
    private fun Content(info: BlockedInfo, now: Long) {
        val lockedUntil = info.lockedUntil
        val locked = lockedUntil != null && lockedUntil > now
        var confirmAt by remember { mutableStateOf<Long?>(null) }
        val canEmergency = locked && info.emergencyLeft > 0 && info.strictness != Strictness.NONE
        val muted = MaterialTheme.colorScheme.onSurfaceVariant

        HeroCard {
            BrandMark(48.dp)
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Badge(info.ruleName, Tone.DANGER)
                Text(stringResource(if (locked) R.string.blocked_title_locked else R.string.blocked_title_expired), style = MaterialTheme.typography.headlineSmall)
            }

            if (locked) {
                Column(Modifier.fillMaxWidth().padding(vertical = 4.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(
                        formatCountdown(lockedUntil - now),
                        style = CountdownTextStyle,
                        fontSize = 64.sp,
                        textAlign = TextAlign.Center,
                    )
                    Text(stringResource(R.string.blocked_unlock_at, formatClock(lockedUntil)), style = MaterialTheme.typography.bodySmall, color = muted)
                }
            } else {
                Banner(stringResource(R.string.blocked_lock_ended), Tone.OK)
            }

            info.last?.let { last ->
                val what = if (last.mode == SessionMode.GOAL) {
                    stringResource(R.string.blocked_last_goal, last.goalText.orEmpty())
                } else {
                    stringResource(R.string.mode_time)
                }
                Banner(stringResource(R.string.blocked_last, what, statusLabel(last.status)))
            }
            error?.let { Banner(it, Tone.DANGER) }

            if (!locked) PrimaryButton(stringResource(R.string.blocked_reset), ::retry)
            if (locked) {
                PrimaryButton(stringResource(R.string.blocked_home), ::leave)
            } else {
                TextButton(
                    onClick = ::leave,
                    modifier = Modifier.fillMaxWidth(),
                    colors = ButtonDefaults.textButtonColors(contentColor = muted),
                ) { Text(stringResource(R.string.blocked_home)) }
            }

            if (canEmergency) {
                HorizontalDivider()
                val wait = confirmAt
                if (wait == null) {
                    TextButton(
                        onClick = { if (info.strictness == Strictness.FRICTION) confirmAt = AppClock.now() + FRICTION_SECONDS * 1000L else unlock() },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.textButtonColors(contentColor = muted),
                    ) { Text(stringResource(R.string.blocked_emergency)) }
                    Text(stringResource(R.string.blocked_emergency_left, info.emergencyLeft), style = MaterialTheme.typography.bodySmall, color = muted, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
                } else {
                    val left = maxOf(0L, (wait - now + 999) / 1000)
                    Text(stringResource(R.string.blocked_friction_hint, FRICTION_SECONDS), style = MaterialTheme.typography.bodySmall, color = muted)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        OutlinedButton(onClick = { confirmAt = null }, modifier = Modifier.weight(1f)) { Text(stringResource(R.string.common_cancel)) }
                        Button(
                            onClick = ::unlock,
                            enabled = left == 0L,
                            colors = ButtonDefaults.buttonColors(
                                containerColor = MaterialTheme.colorScheme.error,
                                contentColor = MaterialTheme.colorScheme.onError,
                            ),
                            modifier = Modifier.weight(1f),
                        ) { Text(if (left > 0) stringResource(R.string.blocked_confirm_wait, left.toInt()) else stringResource(R.string.blocked_confirm)) }
                    }
                }
            }
            if (locked && info.strictness == Strictness.NONE) {
                Text(stringResource(R.string.blocked_no_bypass), style = MaterialTheme.typography.bodySmall, color = muted, modifier = Modifier.fillMaxWidth(), textAlign = TextAlign.Center)
            }
        }
    }

    companion object {
        const val EXTRA_RULE_ID = "ruleId"
        const val EXTRA_PACKAGE = "package"

        /** 当前正在显示的拦截页对应的规则,用于避免重复拉起 */
        @Volatile
        var visibleRuleId: String? = null
    }
}
