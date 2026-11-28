package app.focusgate.platform

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import java.text.Collator
import java.util.Locale

/**
 * packageName: 应用包名
 * label: 应用名称
 */
data class AppInfo(val packageName: String, val label: String)

/** 已安装的、能从桌面启动的应用 */
object InstalledApps {
    /**
     * 列出可以被守门的应用:有桌面入口,且不是受保护的系统应用(桌面、设置、拨号、输入法、本应用)。
     * 按名称排序,中文按拼音。
     */
    fun launchable(context: Context, protectedPackages: ProtectedPackages): List<AppInfo> {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
        val resolved = if (Build.VERSION.SDK_INT >= 33) {
            pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0))
        } else {
            @Suppress("DEPRECATION")
            pm.queryIntentActivities(intent, 0)
        }
        val collator = Collator.getInstance(Locale.CHINA)
        return resolved
            .map { AppInfo(it.activityInfo.packageName, it.loadLabel(pm).toString()) }
            .distinctBy { it.packageName }
            .filter { !protectedPackages.isProtected(it.packageName) }
            .sortedWith { a, b -> collator.compare(a.label, b.label) }
    }
}
