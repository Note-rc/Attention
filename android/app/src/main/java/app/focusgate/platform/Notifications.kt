package app.focusgate.platform

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat
import app.focusgate.R
import app.focusgate.core.CheckInAnswer
import app.focusgate.service.CheckInActionReceiver

/** 通知渠道与通知的构造 */
object Notifications {
    const val CHANNEL_CHECKIN = "checkin"
    const val CHANNEL_KEEPALIVE = "keepalive"
    const val KEEPALIVE_ID = 1001

    fun ensureChannels(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_CHECKIN, context.getString(R.string.channel_checkin), NotificationManager.IMPORTANCE_HIGH),
        )
        nm.createNotificationChannel(
            NotificationChannel(CHANNEL_KEEPALIVE, context.getString(R.string.channel_keepalive), NotificationManager.IMPORTANCE_MIN),
        )
    }

    fun notificationId(ruleId: String): Int = 2000 + (ruleId.hashCode() and 0xFFFF)

    /** 常驻通知,让系统更不容易回收进程 */
    fun keepAlive(context: Context): Notification {
        ensureChannels(context)
        return NotificationCompat.Builder(context, CHANNEL_KEEPALIVE)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(context.getString(R.string.notif_running_title))
            .setContentText(context.getString(R.string.notif_running_text))
            .setOngoing(true)
            .setPriority(NotificationCompat.PRIORITY_MIN)
            .build()
    }

    /**
     * 目标询问通知,带“完成了 / 还没”两个按钮;点击通知本身打开目标应用,回到应用后浮层会继续询问。
     * contentIntent: 点击通知时打开的目标应用,没有则为空
     */
    fun checkIn(context: Context, ruleId: String, ruleName: String, goalText: String?, contentIntent: PendingIntent?): Notification {
        ensureChannels(context)
        val builder = NotificationCompat.Builder(context, CHANNEL_CHECKIN)
            .setSmallIcon(R.drawable.ic_notification)
            .setContentTitle(context.getString(R.string.notif_checkin_title, ruleName))
            .setContentText(goalText ?: "")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .addAction(0, context.getString(R.string.notif_done), answerIntent(context, ruleId, CheckInAnswer.DONE))
            .addAction(0, context.getString(R.string.notif_not_yet), answerIntent(context, ruleId, CheckInAnswer.NOT_YET))
        if (contentIntent != null) builder.setContentIntent(contentIntent)
        return builder.build()
    }

    private fun answerIntent(context: Context, ruleId: String, answer: CheckInAnswer): PendingIntent {
        val intent = Intent(context, CheckInActionReceiver::class.java)
            .putExtra(CheckInActionReceiver.EXTRA_RULE_ID, ruleId)
            .putExtra(CheckInActionReceiver.EXTRA_ANSWER, answer.name)
        val requestCode = notificationId(ruleId) * 3 + answer.ordinal
        return PendingIntent.getBroadcast(context, requestCode, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
    }
}
