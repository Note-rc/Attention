package app.focusgate.debug

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import app.focusgate.Graph
import app.focusgate.core.GuardTarget
import app.focusgate.core.RuleMode
import app.focusgate.core.Strictness
import app.focusgate.core.TargetKind
import app.focusgate.core.createDefaultRule
import app.focusgate.detect.FocusAccessibilityService
import app.focusgate.engine.AppClock
import app.focusgate.engine.SaveRuleResult
import kotlinx.coroutines.launch

private const val TAG = "FocusGateDebug"

/**
 * 仅调试版存在的广播入口,供端到端测试通过 adb 驱动:
 *
 *   RESET                           清空全部数据,并把快进的时钟偏移归零
 *   SEED --es package P [--es mode time|goal|ask] [--es name N] [--ei lockout M] [--ei grace S]
 *        [--ei maxNotDone N] [--es strictness none|friction|relaxed] [--ei interval M] [--es id ID]
 *                                   新建一条以应用 P 为目标的规则
 *   ADVANCE [--ei minutes M] [--ei seconds S]   把引擎时钟快进,并立即结算到期事件
 *   TICK                            立即结算到期事件
 *   OVERLAY                         把浮层当前内容(角标文字、卡片、按钮坐标)以 JSON 写到 logcat
 *   SUPPRESS_GUARD --ei enabled 1|0  模拟系统静默拒绝后台弹页,RESET 时自动恢复
 *
 * 调用方式: adb shell am broadcast -n app.focusgate/app.focusgate.debug.DebugReceiver -a app.focusgate.debug.SEED --es package ...
 */
class DebugReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val pending = goAsync()
        Graph.scope.launch {
            try {
                handle(context, intent)
            } catch (e: Exception) {
                Log.e(TAG, "调试命令失败: ${intent.action}", e)
            } finally {
                pending.finish()
            }
        }
    }

    private suspend fun handle(context: Context, intent: Intent) {
        when (intent.action?.substringAfterLast('.')) {
            "RESET" -> {
                // 清空数据的同时把快进的时钟偏移也归零,每个场景都从真实时间开始
                AppClock.offsetMs = 0
                context.getSharedPreferences("debug", Context.MODE_PRIVATE).edit().clear().apply()
                Graph.engine.resetAll()
                Log.i(TAG, "RESET ok")
            }
            "SEED" -> seed(intent)
            "ADVANCE" -> {
                val ms = intent.getIntExtra("minutes", 0) * 60_000L + intent.getIntExtra("seconds", 0) * 1000L
                AppClock.offsetMs += ms
                context.getSharedPreferences("debug", Context.MODE_PRIVATE).edit().putLong("clockOffsetMs", AppClock.offsetMs).apply()
                Graph.engine.tick()
                Log.i(TAG, "ADVANCE ok offset=${AppClock.offsetMs}")
            }
            "OVERLAY" -> Log.i(TAG, "OVERLAY " + (FocusAccessibilityService.describeOverlay() ?: "null"))
            "TICK" -> {
                Graph.engine.tick()
                Log.i(TAG, "TICK ok")
            }
            "SUPPRESS_GUARD" -> {
                context.getSharedPreferences("debug", Context.MODE_PRIVATE).edit()
                    .putBoolean("suppressGuardActivities", intent.getIntExtra("enabled", 0) != 0).apply()
            }
            else -> Log.w(TAG, "未知命令: ${intent.action}")
        }
    }

    private suspend fun seed(intent: Intent) {
        val pkg = intent.getStringExtra("package") ?: error("缺少 --es package")
        val mode = when (intent.getStringExtra("mode")) {
            "time" -> RuleMode.TIME
            "goal" -> RuleMode.GOAL
            else -> RuleMode.ASK
        }
        val strictness = when (intent.getStringExtra("strictness")) {
            "none" -> Strictness.NONE
            "relaxed" -> Strictness.RELAXED
            else -> Strictness.FRICTION
        }
        val now = AppClock.now()
        val base = createDefaultRule(intent.getStringExtra("id") ?: "r-${now}", "debug", now)
        val rule = base.copy(
            name = intent.getStringExtra("name") ?: "测试规则",
            mode = mode,
            strictness = strictness,
            lockoutMin = if (intent.hasExtra("lockout")) intent.getIntExtra("lockout", 30) else base.lockoutMin,
            graceLeaveSec = if (intent.hasExtra("grace")) intent.getIntExtra("grace", 60) else base.graceLeaveSec,
            maxNotDoneCount = if (intent.hasExtra("maxNotDone")) intent.getIntExtra("maxNotDone", 3) else base.maxNotDoneCount,
            checkInIntervalMin = if (intent.hasExtra("interval")) intent.getIntExtra("interval", 15) else base.checkInIntervalMin,
            targets = listOfNotNull(
                GuardTarget(TargetKind.ANDROID, pkg, label = intent.getStringExtra("label") ?: pkg, addedAt = now),
                // 可选的第二个应用,用来测试一条规则管多个应用
                intent.getStringExtra("package2")?.let {
                    GuardTarget(TargetKind.ANDROID, it, label = intent.getStringExtra("label2") ?: it, addedAt = now)
                },
            ),
        )
        val result = Graph.engine.saveRule(rule)
        Log.i(TAG, "SEED ${if (result is SaveRuleResult.Ok) "ok id=${result.rule.id}" else "失败 $result"}")
    }
}
