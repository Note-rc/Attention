package app.focusgate.detect

import android.accessibilityservice.AccessibilityService
import android.content.Intent
import android.content.res.Configuration
import android.view.accessibility.AccessibilityEvent
import app.focusgate.Graph
import app.focusgate.engine.AppClock
import app.focusgate.log.LogLevel
import app.focusgate.log.i
import app.focusgate.log.w
import app.focusgate.overlay.OverlayController
import app.focusgate.service.KeepAliveService
import app.focusgate.ui.MainActivity
import app.focusgate.ui.GateActivity

/**
 * 前台应用检测 + 浮层宿主。
 * 只订阅窗口切换事件,不读取任何窗口内容;浮层用无障碍覆盖窗口,不需要“显示在其他应用上层”权限。
 */
class FocusAccessibilityService : AccessibilityService() {
    private var overlay: OverlayController? = null

    override fun onServiceConnected() {
        super.onServiceConnected()
        instance = this
        Graph.log.i(TAG, "无障碍服务已连接")
        AccessibilityForegroundDetector.setAvailable(true)
        overlay = OverlayController(this, Graph.engine, AppClock, Graph.protectedPackages, Graph.scope).also { it.start() }
        KeepAliveService.start(this)
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event == null || event.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString() ?: return
        val cls = event.className?.toString()
        if (pkg == packageName && cls == GateActivity::class.java.name) {
            overlay?.clearGuardFallback()
        }
        val transient = isTransient(pkg, cls)
        // 每个窗口事件都留痕,被当作临时窗口忽略的也记(DEBUG):排查“明明没离开却被判成收起”时,
        // 要看的就是前台判定依据的这串原始事件和它们的先后顺序
        Graph.log.log(
            if (transient) LogLevel.DEBUG else LogLevel.INFO,
            TAG,
            "window pkg=$pkg cls=${cls ?: "-"} ${if (transient) "忽略(临时窗口)" else "前台"}",
        )
        if (transient) return
        AccessibilityForegroundDetector.emit(ForegroundEvent(pkg, cls, AppClock.now()))
    }

    override fun onInterrupt() {
        Graph.log.w(TAG, "onInterrupt 无障碍服务被系统中断")
    }

    fun watchGuardLaunch(ruleId: String, packageName: String) {
        overlay?.watchGuardLaunch(ruleId, packageName)
    }

    /** 旋转、折叠屏开合、显示大小变化后,角标要按新的状态栏高度和挖孔区重新定位 */
    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        overlay?.onConfigurationChanged()
    }

    override fun onUnbind(intent: Intent?): Boolean {
        teardown()
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        teardown()
        super.onDestroy()
    }

    private fun teardown() {
        Graph.log.w(TAG, "无障碍服务断开(解绑或销毁),断开期间收不到任何前台变化")
        if (instance === this) instance = null
        AccessibilityForegroundDetector.setAvailable(false)
        overlay?.stop()
        overlay = null
    }

    /**
     * 输入法、系统界面(通知栏、音量条)、权限申请弹窗和本应用自己的守门页、拦截页、浮层只是盖在应用上方的临时窗口,
     * 不代表用户切换了应用,必须忽略,否则弹出键盘、下拉通知栏或授权框就会被当成“离开”。
     * 注意权限控制器只忽略 GrantPermissionsActivity,不整包忽略,避免进入全屏权限管理页时仍算在目标应用内。
     */
    private fun isTransient(pkg: String, cls: String?): Boolean {
        if (pkg == packageName) return cls != MainActivity::class.java.name
        if (pkg == "android" || pkg == "com.android.systemui") return true
        if ((pkg == "com.android.permissioncontroller" || pkg == "com.google.android.permissioncontroller") &&
            cls?.endsWith("GrantPermissionsActivity") == true
        ) {
            return true
        }
        return pkg in Graph.protectedPackages.inputMethodPackages()
    }

    companion object {
        /** 日志模块标记 */
        private const val TAG = "a11y"

        /** 当前已连接的服务实例,用于执行全局动作(回到桌面) */
        @Volatile
        var instance: FocusAccessibilityService? = null
            private set

        /** 当前浮层的描述(调试用),服务未连接时为空 */
        suspend fun describeOverlay(): String? = instance?.overlay?.describe()

        /** 回到桌面,服务未连接时返回 false */
        fun goHome(): Boolean = instance?.performGlobalAction(GLOBAL_ACTION_HOME) ?: false
    }
}

