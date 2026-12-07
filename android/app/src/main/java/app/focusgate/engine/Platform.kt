package app.focusgate.engine

import app.focusgate.core.SessionStatus
import java.util.TimeZone

/**
 * now: 当前时间戳(毫秒)
 * tzOffsetMin: 当前时区相对 UTC 的偏移分钟数
 */
interface Clock {
    fun now(): Long
    fun tzOffsetMin(): Int
}

/**
 * 系统时钟。offsetMs 只在调试版里被调试广播修改,用来在端到端测试里快进时间;正式使用时恒为 0。
 */
object AppClock : Clock {
    @Volatile
    var offsetMs: Long = 0

    override fun now(): Long = System.currentTimeMillis() + offsetMs

    override fun tzOffsetMin(): Int = TimeZone.getDefault().getOffset(now()) / 60_000
}

/**
 * 平台适配:引擎只通过它影响系统,测试里用假实现替换。所有方法立即返回,
 * 实现要自己切到合适的线程,且不能在调用线程里同步回调引擎(引擎持有锁)。
 *
 * scheduleWake: 设置下一次唤醒时间(引擎时钟下的时间戳),传空表示取消
 * launchGate: 在目标应用上方显示守门页;ended 不为空表示刚刚由用户主动结束了一次会话
 * launchBlocked: 在目标应用上方显示拦截页
 * goHome: 回到桌面,用于离开目标应用
 * notifyCheckIn: 发出“目标完成了吗”的通知(浮层不可用时的兜底)
 * cancelCheckIn: 取消该规则的询问通知
 * overlayAvailable: 浮层当前是否可用(无障碍服务已连接)
 * isProtected: 该包名是否受保护,不能被守门(桌面、设置、拨号、本应用等)
 * isHome: 该包名是否是桌面(启动器);回到桌面等同于“收起”目标应用,其他受保护的应用只算后台
 */
interface Platform {
    fun scheduleWake(at: Long?)
    fun launchGate(ruleId: String, packageName: String, ended: SessionStatus?)
    fun launchBlocked(ruleId: String, packageName: String)
    fun goHome()
    fun notifyCheckIn(ruleId: String, ruleName: String, goalText: String?)
    fun cancelCheckIn(ruleId: String)
    fun overlayAvailable(): Boolean
    fun isProtected(packageName: String): Boolean
    fun isHome(packageName: String): Boolean
}
