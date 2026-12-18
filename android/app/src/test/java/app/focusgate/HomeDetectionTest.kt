package app.focusgate

import app.focusgate.platform.HomeCandidate
import app.focusgate.platform.pickRealHomes
import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * 桌面识别:设置里的备用桌面(FallbackHome)不能被当成桌面,否则从目标应用切到“设置”会被误判成回到桌面,
 * 停留满 3 分钟会话就被结束;设计上切到设置只算后台。
 */
class HomeDetectionTest {
    @Test
    fun 真机数据_备用桌面被排除() {
        // OPPO PHY110 上 `cmd package query-activities` 的实际结果
        val candidates = listOf(
            HomeCandidate("com.android.launcher", "com.android.launcher.Launcher", 0),
            HomeCandidate("com.android.settings", "com.android.settings.FallbackHome", -1000),
        )
        assertEquals(setOf("com.android.launcher"), pickRealHomes(candidates))
    }

    @Test
    fun 只按类名也能识别备用桌面() {
        // 个别系统把备用桌面的优先级写成 0,仍然靠类名排除
        val candidates = listOf(
            HomeCandidate("com.android.launcher3", "com.android.launcher3.Launcher", 0),
            HomeCandidate("com.android.settings", "com.android.settings.FallbackHome", 0),
        )
        assertEquals(setOf("com.android.launcher3"), pickRealHomes(candidates))
    }

    @Test
    fun 只按优先级也能识别备用桌面() {
        // 类名不叫 FallbackHome,但优先级是负数,同样只是占位用的
        val candidates = listOf(
            HomeCandidate("com.vendor.launcher", "com.vendor.launcher.Home", 0),
            HomeCandidate("com.vendor.provision", "com.vendor.provision.TempHome", -1000),
        )
        assertEquals(setOf("com.vendor.launcher"), pickRealHomes(candidates))
    }

    @Test
    fun 装了第三方桌面时都算桌面() {
        val candidates = listOf(
            HomeCandidate("com.android.launcher", "com.android.launcher.Launcher", 0),
            HomeCandidate("com.example.nova", "com.example.nova.Home", 0),
            HomeCandidate("com.android.settings", "com.android.settings.FallbackHome", -1000),
        )
        assertEquals(setOf("com.android.launcher", "com.example.nova"), pickRealHomes(candidates))
    }

    @Test
    fun 没有查到任何桌面时返回空() {
        assertEquals(emptySet<String>(), pickRealHomes(emptyList()))
        assertEquals(
            emptySet<String>(),
            pickRealHomes(listOf(HomeCandidate("com.android.settings", "com.android.settings.FallbackHome", -1000))),
        )
    }
}
