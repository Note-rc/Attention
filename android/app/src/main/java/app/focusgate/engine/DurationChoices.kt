package app.focusgate.engine

// 规则编辑页「每次最长」与时长档位的换算:界面上只让用户选一个上限,档位明细由它推导。
// 不新增字段,结果仍然写进 durationOptionsMin / defaultDurationMin,与 Chrome 端、鸿蒙端的数据格式一致。

/** 「每次最长」的常用候选(分钟),同时也是由上限推导档位时使用的阶梯 */
val MAX_DURATION_STEPS: List<Int> = listOf(5, 10, 15, 30, 60)

/**
 * 档位推导的结果
 *
 * options: 可选时长档位(升序去重)
 * defaultMin: 默认选中的时长,一定落在 options 里
 */
data class DurationPlan(val options: List<Int>, val defaultMin: Int)

/**
 * 当前的单次上限,即档位里最大的一档;档位为空时取阶梯里最大的一档
 *
 * options: 规则当前的可选时长档位
 */
fun maxDurationOf(options: List<Int>): Int = options.maxOrNull() ?: MAX_DURATION_STEPS.last()

/**
 * 「每次最长」的候选:常用阶梯,再加上规则里已有的上限(自定义档位时它可能不在阶梯里),升序去重
 *
 * options: 规则当前的可选时长档位
 */
fun maxDurationChoices(options: List<Int>): List<Int> =
    (MAX_DURATION_STEPS + maxDurationOf(options)).distinct().sorted()

/**
 * 按选定的单次上限推导档位:阶梯里不超过上限的档位,上限不在阶梯里时再补上它。
 * 默认时长尽量保留;原值不在新档位里就取不超过它的最大一档,没有则取第一档(与规则校验的兜底一致)。
 *
 * max: 选定的单次上限(分钟)
 * currentDefault: 规则当前的默认时长(分钟)
 */
fun optionsForMax(max: Int, currentDefault: Int): DurationPlan {
    val top = max.coerceAtLeast(1)
    val options = (MAX_DURATION_STEPS.filter { it <= top } + top).distinct().sorted()
    val defaultMin = if (currentDefault in options) currentDefault else options.lastOrNull { it <= currentDefault } ?: options.first()
    return DurationPlan(options, defaultMin)
}
