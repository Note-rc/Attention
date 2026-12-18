package app.focusgate.platform

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import app.focusgate.engine.Clock
import app.focusgate.log.Logger
import app.focusgate.log.i
import app.focusgate.log.w
import app.focusgate.service.WakeReceiver

/** 日志模块标记 */
private const val TAG = "wake"

/**
 * 定时唤醒:进程存活时用 Handler 保证准点,另外登记一个 AlarmManager 闹钟,
 * 这样设备休眠、进程被回收后也能被叫醒。两条路径都只是调用引擎的 tick,重复触发是安全的。
 *
 * clock: 引擎使用的时钟,调试版里可能被快进过,所以要换算成真实的延迟
 * log: 日志出口,记下每次预约和 Handler 路径的触发;闹钟路径的触发由 WakeReceiver 记录
 * onWake: 唤醒时的回调
 */
class WakeScheduler(
    private val context: Context,
    private val clock: Clock,
    private val log: Logger,
    private val onWake: () -> Unit,
) {
    private val handler = Handler(Looper.getMainLooper())
    private var pending: Runnable? = null
    private val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private val alarmIntent: PendingIntent
        get() = PendingIntent.getBroadcast(
            context,
            0,
            Intent(context, WakeReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

    /** 精确闹钟是否可用;不可用时退化为允许延迟的闹钟,Handler 仍然保证进程存活时的精度 */
    fun canScheduleExact(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S || alarmManager.canScheduleExactAlarms()

    fun schedule(at: Long?) {
        handler.post { scheduleOnMain(at) }
    }

    private fun scheduleOnMain(at: Long?) {
        pending?.let(handler::removeCallbacks)
        pending = null
        alarmManager.cancel(alarmIntent)
        if (at == null) {
            log.i(TAG, "取消预约")
            return
        }

        val delay = (at - clock.now()).coerceAtLeast(0)
        val run = Runnable {
            log.i(TAG, "Handler 触发")
            onWake()
        }
        pending = run
        handler.postDelayed(run, delay)

        val triggerAt = System.currentTimeMillis() + delay
        val exact = canScheduleExact()
        try {
            if (exact) {
                alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, alarmIntent)
            } else {
                alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, alarmIntent)
            }
            log.i(TAG, "预约 delay=${delay / 1000}s 精确闹钟=$exact")
        } catch (e: SecurityException) {
            alarmManager.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerAt, alarmIntent)
            log.w(TAG, "预约精确闹钟被拒绝,退化为非精确闹钟 delay=${delay / 1000}s", e)
        }
    }
}
