package app.focusgate.platform

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.PowerManager
import androidx.core.content.ContextCompat
import app.focusgate.log.Logger
import app.focusgate.log.NoopLogger
import app.focusgate.log.i

/**
 * 屏幕状态监视:判断用户是否正在使用设备(屏幕亮着并且已解锁)。
 * 前台应用检测只订阅窗口切换事件,锁屏时既没有“切走”事件,解锁后也不一定有“切回”事件,
 * 所以屏幕熄灭、停在锁屏界面都要单独监听,否则锁屏期间受控应用的计时会照常流逝。
 *
 * 这几个都是系统广播,只能动态注册;进程由常驻前台服务保活,不需要在清单里声明。
 *
 * 注意注册时必须声明为 exported:USER_PRESENT 是由 SystemUI 进程(普通应用 uid,不是 system)发出的,
 * 声明成 not exported 会被系统直接丢弃,表现为解锁后永远收不到。这几个是受保护的广播,
 * 只有系统组件才能发送,其他应用没办法伪造,所以 exported 是安全的。
 */
class ScreenStateMonitor(private val context: Context, private val log: Logger = NoopLogger) {
    private val power = context.getSystemService(PowerManager::class.java)
    private val keyguard = context.getSystemService(KeyguardManager::class.java)
    private var receiver: BroadcastReceiver? = null

    /** 当前是否正在使用设备 */
    fun isPresent(): Boolean = power.isInteractive && !keyguard.isKeyguardLocked

    /** 开始监听,onChange 在每次屏幕或锁屏状态变化时回调,参数为变化后是否正在使用 */
    fun start(onChange: (Boolean) -> Unit) {
        if (receiver != null) return
        val r = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.action) {
                    Intent.ACTION_SCREEN_OFF -> {
                        log.i("screen", "广播 SCREEN_OFF")
                        onChange(false)
                    }
                    // 亮屏时如果还停在锁屏界面,要等 USER_PRESENT 才算回来
                    Intent.ACTION_SCREEN_ON -> {
                        val locked = keyguard.isKeyguardLocked
                        log.i("screen", "广播 SCREEN_ON keyguardLocked=$locked")
                        onChange(!locked)
                    }
                    Intent.ACTION_USER_PRESENT -> {
                        log.i("screen", "广播 USER_PRESENT")
                        onChange(true)
                    }
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        ContextCompat.registerReceiver(context, r, filter, ContextCompat.RECEIVER_EXPORTED)
        receiver = r
    }

    fun stop() {
        receiver?.let { context.unregisterReceiver(it) }
        receiver = null
    }
}
