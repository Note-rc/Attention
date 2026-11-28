package app.focusgate

import app.focusgate.platform.AppInfo
import app.focusgate.platform.SUGGESTED_PACKAGES
import app.focusgate.platform.splitSuggested
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 选应用时“常用”分组:B 站、知乎排最前,只列出已安装的,其余保持原顺序 */
class SuggestedAppsTest {
    private fun app(pkg: String) = AppInfo(pkg, pkg)

    @Test
    fun 哔哩哔哩和知乎排在推荐列表最前面() {
        assertEquals("tv.danmaku.bili", SUGGESTED_PACKAGES.first())
        assertTrue(SUGGESTED_PACKAGES.indexOf("com.zhihu.android") < SUGGESTED_PACKAGES.indexOf("com.ss.android.ugc.aweme"))
    }

    @Test
    fun 只取已安装的并按推荐顺序排列_其余保持原顺序() {
        val installed = listOf(app("com.a.notes"), app("com.zhihu.android"), app("com.b.camera"), app("tv.danmaku.bili"))
        val (suggested, rest) = splitSuggested(installed)
        assertEquals(listOf("tv.danmaku.bili", "com.zhihu.android"), suggested.map { it.packageName })
        assertEquals(listOf("com.a.notes", "com.b.camera"), rest.map { it.packageName })
    }

    @Test
    fun 一个都没装时全部在其余里() {
        val installed = listOf(app("com.a.notes"), app("com.b.camera"))
        val (suggested, rest) = splitSuggested(installed)
        assertTrue(suggested.isEmpty())
        assertEquals(installed, rest)
    }

    @Test
    fun 推荐列表没有重复的包名() {
        assertEquals(SUGGESTED_PACKAGES.size, SUGGESTED_PACKAGES.toSet().size)
    }
}
