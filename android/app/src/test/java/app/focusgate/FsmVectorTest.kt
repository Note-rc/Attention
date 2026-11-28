package app.focusgate

import app.focusgate.core.FsmContext
import app.focusgate.core.FsmEvent
import app.focusgate.core.GuardRule
import app.focusgate.core.LeaveEvent
import app.focusgate.core.RuleRuntime
import app.focusgate.core.RuntimePhase
import app.focusgate.core.StartGoalEvent
import app.focusgate.core.StartTimeEvent
import app.focusgate.core.TickEvent
import app.focusgate.core.nextWakeAt
import app.focusgate.core.phaseOf
import app.focusgate.core.step
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** 会话状态机:跑与 Chrome 端同一份 docs/spec/test-vectors/fsm.json */
class FsmVectorTest {
    private val vector = loadVector("fsm.json")
    private val baseRule = vector["baseRule"]!!.jsonObject
    private val defaultCtx = decode<FsmContext>(vector["ctx"]!!)

    private fun ruleOf(overrides: JsonElement?): GuardRule =
        decode(buildRule(baseRule, overrides?.jsonObject ?: JsonObject(emptyMap())))

    @Test
    fun 所有状态机向量() {
        val cases = vector["cases"]!!.jsonArray
        val failures = mutableListOf<String>()
        for (c in cases) {
            val name = c.jsonObject["name"]!!.jsonPrimitive.content
            try {
                runCase(c.jsonObject)
            } catch (e: Throwable) {
                failures += "$name\n    ${e.message}"
            }
        }
        if (failures.isNotEmpty()) throw AssertionError("${failures.size}/${cases.size} 个状态机用例失败:\n" + failures.joinToString("\n"))
        println("状态机向量: ${cases.size} 个用例全部通过")
    }

    private fun runCase(c: JsonObject) {
        val rule = ruleOf(c["rule"])
        val ctx = c["ctx"]?.let { decode<FsmContext>(it) } ?: defaultCtx
        var runtime = RuleRuntime(ruleId = rule.id)
        c["steps"]!!.jsonArray.forEachIndexed { i, stepEl ->
            val s = stepEl.jsonObject
            val eventJson = s["event"]!!.jsonObject
            val label = "步骤 ${i + 1}: ${eventJson["type"]!!.jsonPrimitive.content}@${eventJson["at"]!!.jsonPrimitive.content}"
            val event = decode<FsmEvent>(eventJson)
            val result = step(runtime, rule, event, ctx)
            val expect = s["expect"]!!.jsonObject
            val effectsJson = encode(result.effects)
            expectSubset(expect["effects"]!!, effectsJson, "$label effects")
            expect["runtime"]?.let {
                expectSubset(it, encode(result.runtime), "$label runtime")
            }
            runtime = result.runtime
        }
    }

    @Test
    fun nextWakeAt向量() {
        val cases = vector["wakeCases"]!!.jsonArray
        for (c in cases) {
            val o = c.jsonObject
            val name = o["name"]!!.jsonPrimitive.content
            val rule = ruleOf(o["rule"])
            val rtJson = o["runtime"]!!.jsonObject
            val withSession = if (rtJson["session"] != null) {
                JsonObject(rtJson + ("session" to buildSession(rtJson["session"]!!.jsonObject)))
            } else {
                rtJson
            }
            val runtime = decode<RuleRuntime>(withSession)
            val expected = o["expect"]
            val actual = nextWakeAt(runtime, rule)
            if (expected == null || expected is JsonNull) assertNull(name, actual) else assertEquals(name, expected.jsonPrimitive.longOrNull, actual)
        }
        println("nextWakeAt 向量: ${cases.size} 个用例全部通过")
    }

    @Test
    fun 不修改传入的运行态和规则且结果确定() {
        val rule = ruleOf(JsonObject(mapOf("mode" to JsonPrimitive("goal"))))
        val started = step(
            RuleRuntime(ruleId = rule.id),
            rule,
            StartGoalEvent(0, "s1", "写完周报初稿", 10),
            defaultCtx,
        )
        val snapshot = started.runtime.copy()
        step(started.runtime, rule, TickEvent(600_000), defaultCtx)
        step(started.runtime, rule, LeaveEvent(1000), defaultCtx)
        assertEquals(snapshot, started.runtime)

        val timeRule = ruleOf(null)
        val event = StartTimeEvent(1000, "s1", 15)
        val a = step(RuleRuntime(ruleId = timeRule.id), timeRule, event, defaultCtx)
        val b = step(RuleRuntime(ruleId = timeRule.id), timeRule, event, defaultCtx)
        assertEquals(a, b)
    }

    @Test
    fun phaseOf反映运行态() {
        val rule = ruleOf(JsonObject(mapOf("mode" to JsonPrimitive("goal"))))
        var rt = RuleRuntime(ruleId = rule.id)
        assertEquals(RuntimePhase.IDLE, phaseOf(rt, 0))
        rt = step(rt, rule, StartGoalEvent(0, "s1", "写完周报初稿", 10), defaultCtx).runtime
        assertEquals(RuntimePhase.GOAL_SESSION, phaseOf(rt, 1000))
        rt = step(rt, rule, TickEvent(600_000), defaultCtx).runtime
        assertEquals(RuntimePhase.CHECK_IN, phaseOf(rt, 600_000))
        assertEquals(RuntimePhase.BLOCKED, phaseOf(RuleRuntime("r1", lockedUntil = 5000), 1000))
        assertEquals(RuntimePhase.IDLE, phaseOf(RuleRuntime("r1", lockedUntil = 5000), 5000))
    }
}
