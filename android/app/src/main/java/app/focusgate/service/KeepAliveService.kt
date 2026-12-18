package app.focusgate.service

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import app.focusgate.Graph
import app.focusgate.log.i
import app.focusgate.log.w
import app.focusgate.platform.Notifications

/**
 * 保活前台服务:只挂一条最低优先级的常驻通知,让系统在内存紧张时更晚回收进程,
 * 定时唤醒和前台检测都依赖进程存活。真正的检测工作在无障碍服务里。
 */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            val type = if (Build.VERSION.SDK_INT >= 34) ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE else 0
            ServiceCompat.startForeground(this, Notifications.KEEPALIVE_ID, Notifications.keepAlive(this), type)
            Graph.log.i(TAG, "保活前台服务已启动 startId=$startId restart=${intent == null}")
        } catch (e: Exception) {
            // 后台启动前台服务可能被系统拒绝,不影响核心功能
            Graph.log.w(TAG, "无法进入前台服务", e)
            stopSelf()
        }
        return START_STICKY
    }

    override fun onDestroy() {
        // 保活服务被停掉意味着进程失去了前台服务的保护,更容易被系统回收
        Graph.log.w(TAG, "保活前台服务被销毁")
        super.onDestroy()
    }

    companion object {
        private const val TAG = "keepalive"

        fun start(context: Context) {
            try {
                ContextCompat.startForegroundService(context, Intent(context, KeepAliveService::class.java))
            } catch (e: Exception) {
                Graph.log.w(TAG, "无法启动保活服务", e)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, KeepAliveService::class.java))
        }
    }
}
