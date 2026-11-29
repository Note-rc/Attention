package app.focusgate.platform

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.inputmethod.InputMethodManager

/**
 * 受保护的应用:桌面、系统设置、拨号、系统界面、输入法和本应用。
 * 它们不能被加入守门列表(否则可能把自己锁在外面,比如关不掉无障碍服务),
 * 也不会触发守门;但切到它们意味着“离开”目标应用。
 */
class ProtectedPackages(private val context: Context) {
    @Volatile
    private var cached: Set<String> = emptySet()

    @Volatile
    private var cachedAt = 0L

    @Volatile
    private var imeCached: Set<String>? = null

    @Volatile
    private var imeCachedAt = 0L

    init {
        runCatching {
            val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) {
                    imeCached = null
                    cachedAt = 0L
                }
            }
            context.contentResolver.registerContentObserver(
                Settings.Secure.getUriFor(Settings.Secure.ENABLED_INPUT_METHODS),
                false,
                observer,
            )
            context.contentResolver.registerContentObserver(
                Settings.Secure.getUriFor(Settings.Secure.DEFAULT_INPUT_METHOD),
                false,
                observer,
            )
        }
    }

    /** 该包名是否受保护 */
    fun isProtected(packageName: String): Boolean = snapshot().contains(packageName)

    /** 输入法的包名,键盘弹出时它的窗口不应被当成“切换了应用”(带缓存并在输入法变更时失效) */
    fun inputMethodPackages(): Set<String> {
        val now = System.currentTimeMillis()
        val cur = imeCached
        if (cur != null && now - imeCachedAt < CACHE_MS) return cur
        val fresh = try {
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            imm.enabledInputMethodList.map { it.packageName }.toSet()
        } catch (e: Exception) {
            emptySet()
        }
        imeCached = fresh
        imeCachedAt = now
        return fresh
    }

    private fun snapshot(): Set<String> {
        val now = System.currentTimeMillis()
        if (now - cachedAt < CACHE_MS && cached.isNotEmpty()) return cached
        val result = compute()
        cached = result
        cachedAt = now
        return result
    }

    private fun compute(): Set<String> {
        val pm = context.packageManager
        val set = mutableSetOf(context.packageName)
        set += FIXED

        fun addAll(intent: Intent) {
            try {
                pm.queryIntentActivities(intent, PackageManager.MATCH_ALL).forEach { set += it.activityInfo.packageName }
            } catch (e: Exception) {
                // 查询失败时保留已有的固定名单
            }
        }
        addAll(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME))
        addAll(Intent(Intent.ACTION_DIAL))
        set += inputMethodPackages()
        return set
    }

    companion object {
        private const val CACHE_MS = 30_000L

        /** 各厂商里固定存在的系统组件 */
        private val FIXED = setOf(
            "android",
            "com.android.systemui",
            "com.android.settings",
            "com.android.emergency",
            "com.android.permissioncontroller",
            "com.google.android.permissioncontroller",
            "com.google.android.packageinstaller",
            "com.android.packageinstaller",
            "com.miui.securitycenter",
            "com.huawei.systemmanager",
        )
    }
}
