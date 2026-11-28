package app.focusgate.detect

import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * packageName: 进入前台的应用包名
 * className: 前台窗口的类名,可能为空
 * at: 事件时间戳(毫秒)
 */
data class ForegroundEvent(
    val packageName: String,
    val className: String?,
    val at: Long,
)

/**
 * 前台应用检测的抽象。引擎只依赖它,不关心背后是无障碍服务、使用情况统计还是别的手段,
 * 以后加入新的实现(例如没有浮层能力的使用情况轮询)不需要改动引擎。
 *
 * events: 前台应用变化事件,已经过滤掉输入法、系统界面等临时窗口
 * available: 检测当前是否可用(例如无障碍服务是否已连接)
 */
interface ForegroundDetector {
    val events: SharedFlow<ForegroundEvent>
    val available: StateFlow<Boolean>
}

/** 无障碍服务实现:由 FocusAccessibilityService 推送事件 */
object AccessibilityForegroundDetector : ForegroundDetector {
    private val _events = MutableSharedFlow<ForegroundEvent>(extraBufferCapacity = 64)
    private val _available = MutableStateFlow(false)

    override val events: SharedFlow<ForegroundEvent> = _events.asSharedFlow()
    override val available: StateFlow<Boolean> = _available.asStateFlow()

    fun emit(event: ForegroundEvent) {
        _events.tryEmit(event)
    }

    fun setAvailable(value: Boolean) {
        _available.value = value
    }
}
