package app.focusgate

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** 中英文字符串资源要一一对应:键一致,带序号的占位符(%1$s、%2$d 等)也一致,避免某个语言缺词或格式化崩溃 */
class StringsParityTest {
    private val entry = Regex("""<string name="([^"]+)"[^>]*>(.*?)</string>""", RegexOption.DOT_MATCHES_ALL)
    private val placeholder = Regex("""%\d+\$[sd]""")

    private fun load(path: String): Map<String, String> {
        val file = listOf(File(path), File("app/$path")).first { it.exists() }
        return entry.findAll(file.readText()).associate { it.groupValues[1] to it.groupValues[2] }
    }

    private val en = load("src/main/res/values/strings.xml")
    private val zh = load("src/main/res/values-zh/strings.xml")

    @Test
    fun 两种语言的键完全一致() {
        assertTrue("英文资源为空", en.isNotEmpty())
        assertEquals("中文缺少: ${en.keys - zh.keys}", emptySet<String>(), en.keys - zh.keys)
        assertEquals("英文缺少: ${zh.keys - en.keys}", emptySet<String>(), zh.keys - en.keys)
    }

    @Test
    fun 两种语言的占位符一致() {
        for ((key, text) in en) {
            val a = placeholder.findAll(text).map { it.value }.toSortedSet()
            val b = placeholder.findAll(zh.getValue(key)).map { it.value }.toSortedSet()
            assertEquals("占位符不一致: $key", a, b)
        }
    }

    @Test
    fun 应用名叫注意力() {
        assertEquals("注意力", zh["app_name"])
        assertEquals("Attention", en["app_name"])
    }

    @Test
    fun 旧的生硬措辞不再出现() {
        val all = zh.values + en.values
        assertTrue(all.none { "不玩了" in it || "算了,不看了" in it || "这会儿先不看了" in it })
    }
}
