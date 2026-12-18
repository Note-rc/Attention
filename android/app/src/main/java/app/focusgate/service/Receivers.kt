package app.focusgate.service

import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import app.focusgate.Graph
import app.focusgate.core.CheckInAnswer
import app.focusgate.log.i
import app.focusgate.platform.Notifications
import kotlinx.coroutines.launch

/** 闹钟到点:结算到期事件,引擎会重新设定下一次唤醒 */
class WakeReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        // 闹钟路径触发的标志。如果只看到 Handler 触发、没有这一行,说明进程一直活着;
        // 如果只有这一行并且前面有“进程启动”,说明进程是被闹钟叫醒重建的
        Graph.log.i("wake", "AlarmManager 触发")
        val pending = goAsync()
        Graph.scope.launch {
            try {
                Graph.engine.tick()
            } finally {
                pending.finish()
            }
        }
    }
}

/** 开机或升级后:加载状态并按存储的会话重设唤醒(无障碍服务由系统自动恢复) */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        Graph.log.i("boot", "收到 ${intent.action}")
        val pending = goAsync()
        Graph.scope.launch {
            try {
                Graph.engine.start()
            } finally {
                pending.finish()
            }
        }
    }
}

/** 询问通知上的“完成了 / 还没”按钮 */
class CheckInActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val ruleId = intent.getStringExtra(EXTRA_RULE_ID) ?: return
        val answer = intent.getStringExtra(EXTRA_ANSWER)?.let { runCatching { CheckInAnswer.valueOf(it) }.getOrNull() } ?: return
        context.getSystemService(NotificationManager::class.java).cancel(Notifications.notificationId(ruleId))
        Graph.log.i("notify", "通知按钮 rule=${ruleId.take(6)} answer=$answer")
        val pending = goAsync()
        Graph.scope.launch {
            try {
                Graph.engine.answer(ruleId, answer)
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val EXTRA_RULE_ID = "ruleId"
        const val EXTRA_ANSWER = "answer"
    }
}
