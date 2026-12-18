package app.focusgate.platform

import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.inputmethod.InputMethodManager
import app.focusgate.log.Logger
import app.focusgate.log.NoopLogger
import app.focusgate.log.i

/**
 * 声明了桌面入口(HOME)的一个 Activity。
 *
 * packageName: 所在应用的包名
 * activityName: Activity 的类名
 * priority: 在 HOME 意图过滤器里声明的优先级,真正的桌面是 0,系统的“备用桌面”是很低的负数
 */
data class HomeCandidate(val packageName: String, val activityName: String, val priority: Int)

/**
 * 从所有声明了 HOME 入口的 Activity 里挑出真正的桌面包名。
 *
 * 每个 Android 的系统设置里都带一个 FallbackHome:它只在开机、真桌面还没就绪时临时占位,优先级是 -1000,
 * 却同样会出现在 HOME 查询结果里。如果把它当桌面,用户从目标应用切去“设置”就会被误判成“回到桌面”,
 * 停留满 3 分钟会话就被结束;而按设计,切到设置、拨号这类受保护的应用只算后台,不会结束会话。
 *
 * candidates: HOME 查询返回的全部 Activity
 */
fun pickRealHomes(candidates: List<HomeCandidate>): Set<String> =
    candidates.filter { it.priority >= 0 && !it.activityName.endsWith("FallbackHome") }.map { it.packageName }.toSet()

/**
 * 受保护的应用:桌面、系统设置、拨号、系统界面、输入法和本应用。
 * 它们不能被加入守门列表(否则可能把自己锁在外面,比如关不掉无障碍服务),
 * 也不会触发守门;但切到它们意味着“离开”目标应用。
 *
 * context: 应用上下文
 * log: 日志出口,桌面名单变化时记一行,方便核对各家系统的桌面识别是否正确
 */
class ProtectedPackages(private val context: Context, private val log: Logger = NoopLogger) {
    @Volatile
    private var cached: Set<String> = emptySet()

    /** 桌面(启动器)的包名,是 [cached] 的子集,与它一起刷新 */
    @Volatile
    private var homeCached: Set<String> = emptySet()

    @Volatile
    private var cachedAt = 0L

    @Volatile
    private var cachedTtlMs = CACHE_MS

    @Volatile
    private var imeCached: Set<String>? = null

    @Volatile
    private var imeCachedAt = 0L

    /** 输入法缓存的有效期:查询成功为 [CACHE_MS],查询失败只缓存很短时间,尽快重试 */
    @Volatile
    private var imeTtlMs = CACHE_MS

    init {
        runCatching {
            val observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
                override fun onChange(selfChange: Boolean) {
                    imeCached = null
                    imeTtlMs = CACHE_MS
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

    /** 该包名是否是桌面(启动器):回到桌面算“收起”目标应用,切到设置、拨号等其他受保护的应用只算后台 */
    fun isHome(packageName: String): Boolean {
        snapshot()
        return homeCached.contains(packageName)
    }

    /** 输入法的包名,键盘弹出时它的窗口不应被当成“切换了应用”(带缓存并在输入法变更时失效) */
    fun inputMethodPackages(): Set<String> {
        val now = System.currentTimeMillis()
        val cur = imeCached
        if (cur != null && now - imeCachedAt < imeTtlMs) return cur
        val queried = try {
            val imm = context.getSystemService(Context.INPUT_METHOD_SERVICE) as InputMethodManager
            imm.enabledInputMethodList.map { it.packageName }.toSet()
        } catch (e: Exception) {
            null
        }
        // 查询失败时沿用上一次成功的结果(没有就先用空集),并且只缓存很短时间,
        // 否则一次异常会让键盘窗口在整个缓存期内都被误判为“切换了应用”
        val fresh = queried ?: cur ?: emptySet()
        imeCached = fresh
        imeCachedAt = now
        imeTtlMs = if (queried != null) CACHE_MS else RETRY_MS
        return fresh
    }

    private fun snapshot(): Set<String> {
        val now = System.currentTimeMillis()
        if (now - cachedAt < cachedTtlMs && cached.isNotEmpty()) return cached
        val result = compute()
        cached = result
        cachedAt = now
        // 输入法查询失败时整份名单也只短暂缓存,等输入法恢复后尽快补全
        cachedTtlMs = if (imeTtlMs == CACHE_MS) CACHE_MS else RETRY_MS
        return result
    }

    private fun compute(): Set<String> {
        val pm = context.packageManager
        val set = mutableSetOf(context.packageName)
        set += FIXED

        fun query(intent: Intent): Set<String> = try {
            pm.queryIntentActivities(intent, PackageManager.MATCH_ALL).map { it.activityInfo.packageName }.toSet()
        } catch (e: Exception) {
            // 查询失败时保留已有的固定名单
            emptySet()
        }
        val homeCandidates = try {
            pm.queryIntentActivities(Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_HOME), PackageManager.MATCH_ALL)
                .map { HomeCandidate(it.activityInfo.packageName, it.activityInfo.name, it.priority) }
        } catch (e: Exception) {
            emptyList()
        }
        // 所有声明了 HOME 入口的应用都受保护(包括设置里的备用桌面),但只有真桌面才算“回到桌面”
        set += homeCandidates.map { it.packageName }
        set += query(Intent(Intent.ACTION_DIAL))
        set += inputMethodPackages()
        // 查询失败时沿用上一次的桌面名单,避免一次异常让“回桌面”被误判成后台
        val previous = homeCached
        homeCached = pickRealHomes(homeCandidates).ifEmpty { previous }
        if (homeCached != previous) {
            log.i("protected", "桌面包名=$homeCached 全部HOME声明者=${homeCandidates.joinToString { "${it.packageName}/${it.activityName.substringAfterLast('.')}(p=${it.priority})" }}")
        }
        return set
    }

    companion object {
        private const val CACHE_MS = 30_000L

        /** 输入法查询失败后的重试间隔 */
        private const val RETRY_MS = 2_000L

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
