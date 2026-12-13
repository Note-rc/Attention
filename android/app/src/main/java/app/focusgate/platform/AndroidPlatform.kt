package app.focusgate.platform

import android.Manifest
import android.app.Application
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import app.focusgate.Graph
import app.focusgate.BuildConfig
import app.focusgate.core.SessionStatus
import app.focusgate.core.TargetKind
import app.focusgate.detect.AccessibilityForegroundDetector
import app.focusgate.detect.FocusAccessibilityService
import app.focusgate.engine.AppClock
import app.focusgate.engine.Platform
import app.focusgate.ui.BlockedActivity
import app.focusgate.ui.GateActivity
import kotlinx.coroutines.launch

private const val TAG = "FocusGate"

/** 同一个页面在这么短的时间内不重复拉起,目标应用连续发出的窗口事件会触发多次 open */
private const val RELAUNCH_GUARD_MS = 1500L

/**
 * 引擎的 Android 实现:唤醒、守门页、拦截页、回桌面、通知。
 * 引擎在后台线程调用这里,所有界面操作都切到主线程。
 */
class AndroidPlatform(
    private val app: Application,
    private val protectedPackages: ProtectedPackages,
) : Platform {
    private val main = Handler(Looper.getMainLooper())
    private val lastLaunch = HashMap<String, Long>()
    private val wake = WakeScheduler(app, AppClock) { Graph.scope.launch { Graph.engine.tick() } }

    val wakeScheduler: WakeScheduler get() = wake

    override fun scheduleWake(at: Long?) = wake.schedule(at)

    override fun launchGate(ruleId: String, packageName: String, ended: SessionStatus?) {
        // 用户主动结束会话后要立刻重新显示,不受防抖限制
        if (ended == null && !allowLaunch("gate:$ruleId", GateActivity.visibleRuleId == ruleId)) return
        val intent = Intent(app, GateActivity::class.java)
            .putExtra(GateActivity.EXTRA_RULE_ID, ruleId)
            .putExtra(GateActivity.EXTRA_PACKAGE, packageName)
            .putExtra(GateActivity.EXTRA_ENDED, ended?.name)
        startGuardTask(intent, ruleId, packageName, blocked = false)
    }

    override fun launchBlocked(ruleId: String, packageName: String) {
        if (!allowLaunch("blocked:$ruleId", BlockedActivity.visibleRuleId == ruleId)) return
        val intent = Intent(app, BlockedActivity::class.java)
            .putExtra(BlockedActivity.EXTRA_RULE_ID, ruleId)
            .putExtra(BlockedActivity.EXTRA_PACKAGE, packageName)
        startGuardTask(intent, ruleId, packageName, blocked = true)
    }

    override fun goHome() {
        main.post {
            if (!FocusAccessibilityService.goHome()) {
                startTask(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME))
            }
        }
    }

    override fun notifyCheckIn(ruleId: String, ruleName: String, goalText: String?) {
        if (!canPostNotifications()) return
        val open = packageOfRule(ruleId)?.let { app.packageManager.getLaunchIntentForPackage(it) }?.let {
            PendingIntent.getActivity(app, Notifications.notificationId(ruleId), it, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        }
        val notification = Notifications.checkIn(app, ruleId, ruleName, goalText, open)
        app.getSystemService(NotificationManager::class.java).notify(Notifications.notificationId(ruleId), notification)
    }

    override fun cancelCheckIn(ruleId: String) {
        app.getSystemService(NotificationManager::class.java).cancel(Notifications.notificationId(ruleId))
    }

    override fun overlayAvailable(): Boolean = AccessibilityForegroundDetector.available.value

    override fun isProtected(packageName: String): Boolean = protectedPackages.isProtected(packageName)

    override fun isHome(packageName: String): Boolean = protectedPackages.isHome(packageName)

    fun canPostNotifications(): Boolean =
        android.os.Build.VERSION.SDK_INT < 33 ||
            ContextCompat.checkSelfPermission(app, Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun packageOfRule(ruleId: String): String? {
        val state = Graph.engine.state.value ?: return null
        val activeTarget = state.runtime[ruleId]?.session?.targetValue?.takeIf { it.isNotBlank() }
        if (activeTarget != null) return activeTarget
        return state.rules.firstOrNull { it.id == ruleId }
            ?.targets?.firstOrNull { it.kind == TargetKind.ANDROID }?.value
    }

    @Synchronized
    private fun allowLaunch(key: String, visible: Boolean): Boolean {
        if (visible) return false
        val now = System.currentTimeMillis()
        if (now - (lastLaunch[key] ?: 0) < RELAUNCH_GUARD_MS) return false
        lastLaunch[key] = now
        return true
    }

    private fun startGuardTask(intent: Intent, ruleId: String, packageName: String, blocked: Boolean) {
        // 调试版可以模拟系统静默拒绝后台启动,验证覆盖窗口兜底。正式版始终尝试启动。
        val suppressed = BuildConfig.DEBUG && app.getSharedPreferences("debug", 0)
            .getBoolean("suppressGuardActivities", false)
        if (!suppressed) startTask(intent)
        main.post {
            FocusAccessibilityService.instance?.watchGuardLaunch(ruleId, packageName, blocked)
        }
    }

    /** startActivity 可能被系统静默拒绝,不能把“没有抛异常”当作页面已经显示。 */
    private fun startTask(intent: Intent) {
        intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION)
        main.post {
            try {
                app.startActivity(intent)
            } catch (e: Exception) {
                Log.w(TAG, "启动页面失败: ${intent.component?.shortClassName}", e)
            }
        }
    }
}
