package app.focusgate.platform

import android.app.AlarmManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.app.NotificationManagerCompat
import app.focusgate.detect.AccessibilityForegroundDetector
import app.focusgate.detect.FocusAccessibilityService

/**
 * accessibility: 系统设置里是否已开启本应用的无障碍服务(只代表用户开了开关,不代表服务在运行,检测前台应用和显示浮层都靠它,是唯一必需的权限)
 * accessibilityConnected: 无障碍服务是否已经连上、真正在运行。进程被系统清理后服务会掉线,但设置里的开关仍然是开着的
 * notifications: 通知是否可用(目标不在前台时用通知询问)
 * exactAlarm: 能否准点唤醒(Android 12 到 12L 需要用户授权,13 以上由 USE_EXACT_ALARM 声明,更低版本不需要)
 * batteryUnrestricted: 是否已不受电池优化限制(受限时进程更容易被系统回收)
 */
data class PermissionStatus(
    val accessibility: Boolean,
    val accessibilityConnected: Boolean,
    val notifications: Boolean,
    val exactAlarm: Boolean,
    val batteryUnrestricted: Boolean,
)

/**
 * 无障碍服务的运行状态。
 * OFF: 设置里没开
 * RUNNING: 已开启,服务在运行
 * STARTING: 已开启,服务还没连上,但还在系统绑定服务所需的等待时间内(刚开启或刚启动进程)
 * STALLED: 已开启,等了很久服务仍没连上。系统把它记成了“已崩溃”,不会自己再拉起,必须在设置里关掉再打开
 */
enum class AccessibilityHealth { OFF, RUNNING, STARTING, STALLED }

/** 系统绑定无障碍服务通常几百毫秒内完成,超过这个时间还没连上就当作停摆 */
const val ACCESSIBILITY_BIND_GRACE_MS = 3_000L

/**
 * 判断无障碍服务的运行状态。
 * enabled: 设置里是否已开启
 * connected: 服务是否已连上
 * waitedMs: 已开启但还没连上的持续时间(毫秒)
 */
fun accessibilityHealth(enabled: Boolean, connected: Boolean, waitedMs: Long): AccessibilityHealth = when {
    !enabled -> AccessibilityHealth.OFF
    connected -> AccessibilityHealth.RUNNING
    waitedMs < ACCESSIBILITY_BIND_GRACE_MS -> AccessibilityHealth.STARTING
    else -> AccessibilityHealth.STALLED
}

/** 读取权限状态,以及跳转到对应的系统设置页 */
object Permissions {
    fun read(context: Context): PermissionStatus = PermissionStatus(
        accessibility = isAccessibilityEnabled(context),
        // 服务和本类在同一个进程里,连上和断开时由服务自己更新,进程重启后默认是未连接
        accessibilityConnected = AccessibilityForegroundDetector.available.value,
        notifications = NotificationManagerCompat.from(context).areNotificationsEnabled(),
        exactAlarm = Build.VERSION.SDK_INT < 31 || context.getSystemService(AlarmManager::class.java).canScheduleExactAlarms(),
        batteryUnrestricted = context.getSystemService(PowerManager::class.java).isIgnoringBatteryOptimizations(context.packageName),
    )

    /** 系统设置里记录的已启用服务列表中是否有本应用的无障碍服务 */
    fun isAccessibilityEnabled(context: Context): Boolean {
        val enabled = Settings.Secure.getString(context.contentResolver, Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES) ?: return false
        val me = ComponentName(context, FocusAccessibilityService::class.java)
        // 列表里可能是完整类名,也可能是缩写形式,统一解析后再比较
        return enabled.split(':').any { ComponentName.unflattenFromString(it) == me }
    }

    fun accessibilitySettings(): Intent = Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS)

    /** 应用信息页:Android 13 以上侧载应用要先在这里的菜单里“允许受限制的设置”,才能开启无障碍;也是自启动等厂商设置的入口 */
    fun appDetails(context: Context): Intent =
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:${context.packageName}"))

    fun notificationSettings(context: Context): Intent =
        Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)

    fun exactAlarmSettings(context: Context): Intent =
        if (Build.VERSION.SDK_INT >= 31) {
            Intent(Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM, Uri.parse("package:${context.packageName}"))
        } else {
            appDetails(context)
        }

    /** 本应用的语言设置页(Android 13 以上才有);更低版本退回应用信息页 */
    fun appLocaleSettings(context: Context): Intent =
        if (Build.VERSION.SDK_INT >= 33) {
            Intent(Settings.ACTION_APP_LOCALE_SETTINGS, Uri.parse("package:${context.packageName}"))
        } else {
            appDetails(context)
        }

    /** 电池优化列表页,不需要申请“忽略电池优化”这个受商店限制的权限 */
    fun batterySettings(): Intent = Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS)

    /** 打开设置页,厂商系统缺少对应页面时退回应用信息页 */
    fun open(context: Context, intent: Intent) {
        try {
            context.startActivity(intent)
        } catch (e: Exception) {
            try {
                context.startActivity(appDetails(context))
            } catch (_: Exception) {
                // 连应用信息页都打不开就没有别的办法了
            }
        }
    }
}
