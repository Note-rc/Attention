package app.focusgate

import app.focusgate.core.GuardRule
import app.focusgate.core.RuleEditContext
import app.focusgate.core.Session
import app.focusgate.core.Settings
import app.focusgate.core.mergeRules
import app.focusgate.core.mergeSessions
import app.focusgate.core.mergeSettings
import app.focusgate.core.pickNewer
import app.focusgate.core.SyncMeta
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Test

/** 合并:跑与 Chrome 端同一份 docs/spec/test-vectors/merge.json */
class MergeVectorTest {
    private val vector = loadVector("merge.json")
    private val baseRule = vector["baseRule"]!!.jsonObject
    private val baseSession = vector["baseSession"]!!.jsonObject
    private val baseSettings = vector["baseSettings"]!!.jsonObject

    private fun runAll(label: String, cases: JsonArray, body: (JsonObject) -> Unit) {
        val failures = mutableListOf<String>()
        for (c in cases) {
            val o = c.jsonObject
            try {
                body(o)
            } catch (e: Throwable) {
                failures += "${o["name"]!!.jsonPrimitive.content}\n    ${e.message}"
            }
        }
        if (failures.isNotEmpty()) throw AssertionError("$label ${failures.size}/${cases.size} 个用例失败:\n" + failures.joinToString("\n"))
        println("$label: ${cases.size} 个用例全部通过")
    }

    @Test
    fun mergeRules向量() = runAll("mergeRules", vector["ruleCases"]!!.jsonArray) { c ->
        val local = c["local"]!!.jsonArray.map { decode<GuardRule>(buildRule(baseRule, it.jsonObject)) }
        val remote = c["remote"]!!.jsonArray.map { decode<GuardRule>(buildRule(baseRule, it.jsonObject)) }
        val ctxJson = c["ctx"]!!.jsonObject
        val ctx = RuleEditContext(ctxJson["deviceId"]!!.jsonPrimitive.content, ctxJson["cooldownMin"]!!.jsonPrimitive.int)
        val now = c["now"]!!.jsonPrimitive.long
        val result = mergeRules(local, remote, now, ctx)
        expectSubset(JsonArray(c["expect"]!!.jsonArray.map { buildRule(JsonObject(emptyMap()), it.jsonObject) }), encode(result))
        // 幂等:再合并一次同样的远端数据,结果不变
        assertEquals("幂等", result, mergeRules(result, remote, now + 1, ctx))
    }

    @Test
    fun mergeSessions向量() = runAll("mergeSessions", vector["sessionCases"]!!.jsonArray) { c ->
        val local = c["local"]!!.jsonArray.map { decode<Session>(buildSession(it.jsonObject, baseSession)) }
        val remote = c["remote"]!!.jsonArray.map { decode<Session>(buildSession(it.jsonObject, baseSession)) }
        val result = mergeSessions(local, remote)
        expectSubset(c["expect"]!!, encode(result))
        assertEquals("幂等", result, mergeSessions(result, remote))
    }

    @Test
    fun mergeSettings向量() = runAll("mergeSettings", vector["settingsCases"]!!.jsonArray) { c ->
        val local = decode<Settings>(buildSettings(baseSettings, c["local"]!!.jsonObject))
        val remote = decode<Settings>(buildSettings(baseSettings, c["remote"]!!.jsonObject))
        expectSubset(c["expect"]!!, encode(mergeSettings(local, remote, c["now"]!!.jsonPrimitive.long)))
    }

    private data class Meta(
        override val deviceId: String,
        override val updatedAt: Long,
        override val schemaVersion: Int = 1,
        override val deleted: Boolean = false,
    ) : SyncMeta

    @Test
    fun pickNewer结果与参数顺序无关() {
        val a = Meta("dev-a", 100)
        val b = Meta("dev-b", 100)
        val c = Meta("dev-a", 200)
        assertSame(b, pickNewer(a, b))
        assertSame(b, pickNewer(b, a))
        assertSame(c, pickNewer(a, c))
        assertSame(c, pickNewer(c, a))
    }

    @Test
    fun pickNewer完全相同时取第一个() {
        val a = Meta("dev-a", 100)
        val a2 = a.copy()
        assertSame(a, pickNewer(a, a2))
    }
}
