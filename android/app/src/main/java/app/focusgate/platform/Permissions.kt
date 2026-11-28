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
import app.focusgate.detect.FocusAccessibilityService

/**
 * accessibility: 无障碍服务是否已开启(检测前台应用和显示浮层都靠它,是唯一必需的权限)
 * notifications: 通知是否可用(目标不在前台时用通知询问)
 * exactAlarm: 能否准点唤醒(Android 12 到 12L 需要用户授权,13 以上由 USE_EXACT_ALARM 声明,更低版本不需要)
 * batteryUnrestricted: 是否已不受电池优化限制(受限时进程更容易被系统回收)
 */
data class PermissionStatus(
    val accessibility: Boolean,
    val notifications: Boolean,
    val exactAlarm: Boolean,
    val batteryUnrestricted: Boolean,
)

/** 读取权限状态,以及跳转到对应的系统设置页 */
object Permissions {
    fun read(context: Context): PermissionStatus = PermissionStatus(
        accessibility = isAccessibilityEnabled(context),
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
