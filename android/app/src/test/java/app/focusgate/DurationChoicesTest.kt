package app.focusgate

import app.focusgate.core.createDefaultRule
import app.focusgate.engine.DurationPlan
import app.focusgate.engine.maxDurationChoices
import app.focusgate.engine.maxDurationOf
import app.focusgate.engine.optionsForMax
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class DurationChoicesTest {
    @Test
    fun 默认规则的上限是30分钟且和默认档位一致() {
        val rule = createDefaultRule("r1", "dev", 0)
        assertEquals(30, maxDurationOf(rule.durationOptionsMin))
        assertEquals(DurationPlan(rule.durationOptionsMin, rule.defaultDurationMin), optionsForMax(30, rule.defaultDurationMin))
    }

    @Test
    fun 档位取阶梯里不超过上限的部分() {
        assertEquals(listOf(5), optionsForMax(5, 15).options)
        assertEquals(listOf(5, 10), optionsForMax(10, 15).options)
        assertEquals(listOf(5, 10, 15), optionsForMax(15, 15).options)
        assertEquals(listOf(5, 10, 15, 30, 60), optionsForMax(60, 15).options)
    }

    @Test
    fun 上限不在阶梯里时补上它() {
        assertEquals(listOf(5, 10, 15, 30, 45), optionsForMax(45, 15).options)
        assertEquals(listOf(1), optionsForMax(1, 15).options)
        assertEquals(listOf(5, 10, 15, 30, 60, 120), optionsForMax(120, 15).options)
    }

    @Test
    fun 默认时长尽量保留否则落到不超过它的最大一档() {
        assertEquals(15, optionsForMax(60, 15).defaultMin)
        assertEquals(10, optionsForMax(10, 15).defaultMin)
        assertEquals(5, optionsForMax(5, 30).defaultMin)
        // 原默认值小于所有档位时取第一档
        assertEquals(1, optionsForMax(1, 0).defaultMin)
        // 自定义的默认值(如 20)不在新档位里,取不超过它的最大档
        assertEquals(15, optionsForMax(30, 20).defaultMin)
    }

    @Test
    fun 默认时长一定在档位里() {
        for (max in listOf(1, 5, 7, 10, 15, 30, 45, 60, 90, 240)) {
            for (def in listOf(0, 1, 5, 12, 15, 20, 30, 100)) {
                val plan = optionsForMax(max, def)
                assertTrue("max=$max def=$def -> $plan", plan.defaultMin in plan.options)
                assertEquals(max, plan.options.last())
            }
        }
    }

    @Test
    fun 候选包含阶梯和已有的自定义上限() {
        assertEquals(listOf(5, 10, 15, 30, 60), maxDurationChoices(listOf(5, 10, 15, 30)))
        assertEquals(listOf(5, 10, 15, 30, 45, 60), maxDurationChoices(listOf(5, 45)))
        assertEquals(listOf(1, 5, 10, 15, 30, 60), maxDurationChoices(listOf(1)))
        assertEquals(listOf(5, 10, 15, 30, 60, 120), maxDurationChoices(listOf(5, 120)))
    }

    @Test
    fun 档位为空时按阶梯的最大一档处理() {
        assertEquals(60, maxDurationOf(emptyList()))
        assertEquals(listOf(5, 10, 15, 30, 60), maxDurationChoices(emptyList()))
    }
}
