package app.focusgate

import android.app.Application
import android.util.Log
import app.focusgate.data.FileStateStore
import app.focusgate.detect.AccessibilityForegroundDetector
import app.focusgate.detect.ForegroundDetector
import app.focusgate.engine.AppClock
import app.focusgate.engine.Engine
import app.focusgate.platform.AndroidPlatform
import app.focusgate.platform.ProtectedPackages
import app.focusgate.platform.ScreenStateMonitor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import java.io.File

private const val TAG = "FocusGate"

/**
 * 对象图:应用内唯一的引擎、平台适配和前台检测器。
 * 服务、广播接收器、界面都经由它访问同一个引擎;进程被杀重启后由 App.onCreate 重新建立。
 */
object Graph {
    lateinit var app: Application
        private set
    lateinit var protectedPackages: ProtectedPackages
        private set
    lateinit var platform: AndroidPlatform
        private set
    lateinit var engine: Engine
        private set

    /** 前台检测器,目前只有无障碍服务一种实现,换实现只需要改这里 */
    val detector: ForegroundDetector = AccessibilityForegroundDetector

    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    fun init(application: Application) {
        app = application
        protectedPackages = ProtectedPackages(application)
        platform = AndroidPlatform(application, protectedPackages)
        engine = Engine(
            store = FileStateStore(File(application.filesDir, "state.json")),
            clock = AppClock,
            platform = platform,
            onError = { Log.w(TAG, "副作用执行失败", it) },
        )

        // 前台变化和屏幕状态变化共用一个队列、一个消费者,保证按发生顺序依次处理
        val signals = Channel<Signal>(Channel.UNLIMITED)
        val screen = ScreenStateMonitor(application)
        signals.trySend(Signal.Screen(screen.isPresent()))
        screen.start { signals.trySend(Signal.Screen(it)) }
        scope.launch {
            detector.events.collect { signals.trySend(Signal.Foreground(it.packageName)) }
        }
        scope.launch {
            engine.start()
            var present: Boolean? = null
            for (signal in signals) {
                try {
                    when (signal) {
                        is Signal.Foreground -> {
                            // 兜底:有的系统不一定把解锁广播送到后台应用,前台事件到来时再核对一次真实的屏幕状态
                            val actual = screen.isPresent()
                            if (present != null && present != actual) {
                                present = actual
                                engine.onScreen(actual)
                            }
                            engine.onForeground(signal.packageName)
                        }
                        is Signal.Screen -> {
                            present = signal.present
                            engine.onScreen(signal.present)
                        }
                    }
                } catch (e: Exception) {
                    Log.w(TAG, "处理状态变化失败: $signal", e)
                }
            }
        }
    }

    /** 引擎需要响应的外部变化 */
    private sealed interface Signal {
        /** packageName: 进入前台的应用包名 */
        data class Foreground(val packageName: String) : Signal

        /** present: 屏幕亮着并且已解锁 */
        data class Screen(val present: Boolean) : Signal
    }
}
