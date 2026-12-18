package app.focusgate

import android.app.Application
import android.os.Build
import android.os.Process
import android.util.Log
import app.focusgate.data.FileStateStore
import app.focusgate.detect.AccessibilityForegroundDetector
import app.focusgate.detect.ForegroundDetector
import app.focusgate.engine.AppClock
import app.focusgate.engine.Engine
import app.focusgate.log.FileLogger
import app.focusgate.log.LogLevel
import app.focusgate.log.e
import app.focusgate.log.i
import app.focusgate.log.w
import app.focusgate.platform.AndroidPlatform
import app.focusgate.platform.ProtectedPackages
import app.focusgate.platform.ScreenStateMonitor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import java.io.File

/** 系统日志(logcat)里的统一标签,`adb logcat -s FocusGate` 可以实时查看 */
private const val LOGCAT_TAG = "FocusGate"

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

    /** 全应用共用的日志:写到文件(跨进程重启保留),同时镜像到 logcat。服务、接收器、界面都用它记录排查线索 */
    lateinit var log: FileLogger
        private set

    /** 前台检测器,目前只有无障碍服务一种实现,换实现只需要改这里 */
    val detector: ForegroundDetector = AccessibilityForegroundDetector

    val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    fun init(application: Application) {
        app = application
        log = FileLogger(
            dir = File(application.filesDir, "logs"),
            pid = Process.myPid(),
            mirror = ::mirrorToLogcat,
        )
        // 每次进程启动都留一条分隔标记:日志里出现它就说明进程被重建过,是排查“被系统回收”的直接证据
        log.marker(
            "进程启动 pid=${Process.myPid()} v${BuildConfig.VERSION_NAME} debug=${BuildConfig.DEBUG} " +
                "${Build.MANUFACTURER} ${Build.MODEL} Android ${Build.VERSION.RELEASE}(${Build.VERSION.SDK_INT})",
        )

        protectedPackages = ProtectedPackages(application, log)
        platform = AndroidPlatform(application, protectedPackages, log)
        engine = Engine(
            store = FileStateStore(File(application.filesDir, "state.json")),
            clock = AppClock,
            platform = platform,
            onError = { log.e("engine", "副作用执行失败", it) },
            log = log,
        )

        // 前台变化和屏幕状态变化共用一个队列、一个消费者,保证按发生顺序依次处理
        val signals = Channel<Signal>(Channel.UNLIMITED)
        val screen = ScreenStateMonitor(application, log)
        val initialPresent = screen.isPresent()
        log.i("screen", "初始状态 present=$initialPresent")
        signals.trySend(Signal.Screen(initialPresent))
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
                                log.w("screen", "屏幕广播与实际状态不一致(广播丢失?) 已知=$present 实际=$actual,以实际为准")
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
                    log.e("graph", "处理状态变化失败: $signal", e)
                }
            }
        }
    }

    /** 把日志同步镜像到 logcat,方便 `adb logcat -s FocusGate` 实时观察 */
    private fun mirrorToLogcat(level: LogLevel, tag: String, message: String, error: Throwable?) {
        val priority = when (level) {
            LogLevel.DEBUG -> Log.DEBUG
            LogLevel.INFO -> Log.INFO
            LogLevel.WARN -> Log.WARN
            LogLevel.ERROR -> Log.ERROR
        }
        val text = "[$tag] $message"
        Log.println(priority, LOGCAT_TAG, if (error != null) text + "\n" + Log.getStackTraceString(error) else text)
    }

    /** 引擎需要响应的外部变化 */
    private sealed interface Signal {
        /** packageName: 进入前台的应用包名 */
        data class Foreground(val packageName: String) : Signal

        /** present: 屏幕亮着并且已解锁 */
        data class Screen(val present: Boolean) : Signal
    }
}
