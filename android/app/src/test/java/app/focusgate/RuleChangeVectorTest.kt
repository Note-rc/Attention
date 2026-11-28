package app.focusgate

import app.focusgate.core.GuardRule
import app.focusgate.core.RuleEditContext
import app.focusgate.core.Settings
import app.focusgate.core.SettingsEditContext
import app.focusgate.core.applyDuePending
import app.focusgate.core.applyDueSettings
import app.focusgate.core.effectiveView
import app.focusgate.core.planRuleEdit
import app.focusgate.core.planSettingsEdit
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.long
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Test

/** 规则修改:跑与 Chrome 端同一份 docs/spec/test-vectors/rule-change.json */
class RuleChangeVectorTest {
    private val vector = loadVector("rule-change.json")
    private val baseRule = vector["baseRule"]!!.jsonObject
    private val baseSettings = vector["baseSettings"]!!.jsonObject

    private fun rule(overrides: JsonObject): GuardRule = decode(buildRule(baseRule, overrides))
    private fun settings(overrides: JsonObject): Settings = decode(buildSettings(baseSettings, overrides))

    private fun editCtx(o: JsonObject) = RuleEditContext(o["deviceId"]!!.jsonPrimitive.content, o["cooldownMin"]!!.jsonPrimitive.int)

    /** 把每个用例的失败收集起来一起报告,方便一次看到所有不一致 */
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
    fun planRuleEdit向量() = runAll("planRuleEdit", vector["cases"]!!.jsonArray) { c ->
        val current = c["current"]?.takeIf { it !is JsonNull }?.let { rule(it.jsonObject) }
        val draft = rule(c["draft"]!!.jsonObject)
        val result = planRuleEdit(current, draft, c["now"]!!.jsonPrimitive.long, editCtx(c["ctx"]!!.jsonObject))
        expectSubset(expandTargetsDeep(c["expect"]!!.jsonObject["rule"]!!), encode(result))
    }

    @Test
    fun applyDuePending向量() = runAll("applyDuePending", vector["dueCases"]!!.jsonArray) { c ->
        val result = applyDuePending(rule(c["rule"]!!.jsonObject), c["now"]!!.jsonPrimitive.long)
        expectSubset(expandTargetsDeep(c["expect"]!!), encode(result))
    }

    @Test
    fun effectiveView向量() = runAll("effectiveView", vector["viewCases"]!!.jsonArray) { c ->
        expectSubset(c["expect"]!!, encode(effectiveView(rule(c["rule"]!!.jsonObject))))
    }

    @Test
    fun planSettingsEdit向量() = runAll("planSettingsEdit", vector["settingsCases"]!!.jsonArray) { c ->
        val ctx = SettingsEditContext(c["ctx"]!!.jsonObject["deviceId"]!!.jsonPrimitive.content)
        val result = planSettingsEdit(
            settings(c["current"]!!.jsonObject),
            settings(c["draft"]!!.jsonObject),
            c["now"]!!.jsonPrimitive.long,
            ctx,
        )
        expectSubset(c["expect"]!!, encode(result))
    }

    @Test
    fun applyDueSettings向量() = runAll("applyDueSettings", vector["settingsDueCases"]!!.jsonArray) { c ->
        val result = applyDueSettings(settings(c["settings"]!!.jsonObject), c["now"]!!.jsonPrimitive.long)
        expectSubset(c["expect"]!!, encode(result))
    }

    // ---- 性质 ----

    private val base = rule(JsonObject(emptyMap()))
    private val ctx = RuleEditContext("dev-a", 10)

    @Test
    fun 草稿与当前相同时原样返回() {
        assertSame(base, planRuleEdit(base, base.copy(), 5000, ctx))
    }

    @Test
    fun 先放宽再原样保存待生效时间不被重置() {
        val first = planRuleEdit(base, base.copy(lockoutMin = 10), 1000, ctx)
        assertEquals(601_000L, first.pendingChange?.effectiveAt)
        val second = planRuleEdit(first, effectiveView(first), 300_000, ctx)
        assertEquals(601_000L, second.pendingChange?.effectiveAt)
    }

    @Test
    fun 到点后应用待生效改动等价于直接放宽() {
        val edited = planRuleEdit(base, base.copy(lockoutMin = 10, enabled = false), 1000, ctx)
        val applied = applyDuePending(edited, 601_000)
        assertEquals(10, applied.lockoutMin)
        assertEquals(false, applied.enabled)
        assertNull(applied.pendingChange)
    }
}
