package app.focusgate

import app.focusgate.core.FocusJson
import kotlinx.serialization.serializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File

// 共享测试向量的加载、简写展开和子集匹配,语义见 docs/spec/test-vectors/README.md,与 Chrome 端 tests/helpers/vectors.ts 对应。

private fun findVectorDir(): File {
    var dir: File? = File(System.getProperty("user.dir")).absoluteFile
    while (dir != null) {
        val candidate = File(dir, "docs/spec/test-vectors")
        if (candidate.isDirectory) return candidate
        dir = dir.parentFile
    }
    error("找不到 docs/spec/test-vectors,当前目录: ${System.getProperty("user.dir")}")
}

inline fun <reified T> decode(element: JsonElement): T = FocusJson.decodeFromJsonElement(serializer<T>(), element)

inline fun <reified T> encode(value: T): JsonElement = FocusJson.encodeToJsonElement(serializer<T>(), value)

fun loadVector(name: String): JsonObject =
    FocusJson.parseToJsonElement(File(findVectorDir(), name).readText()).jsonObject

/** 展开目标简写 `kind:value[/pathPrefix]` */
fun expandTarget(t: JsonElement): JsonElement {
    if (t !is JsonPrimitive || !t.isString) return t
    val text = t.content
    val colon = text.indexOf(':')
    val kind = text.substring(0, colon)
    val rest = text.substring(colon + 1)
    val fields = linkedMapOf<String, JsonElement>("kind" to JsonPrimitive(kind))
    val slash = rest.indexOf('/')
    if (kind != "web" || slash < 0) {
        fields["value"] = JsonPrimitive(rest)
    } else {
        fields["value"] = JsonPrimitive(rest.substring(0, slash))
        fields["pathPrefix"] = JsonPrimitive(rest.substring(slash))
    }
    fields["addedAt"] = JsonPrimitive(0)
    return JsonObject(fields)
}

/** 递归展开对象里所有名为 targets 的字符串数组 */
fun expandTargetsDeep(value: JsonElement): JsonElement = when (value) {
    is JsonArray -> JsonArray(value.map { expandTargetsDeep(it) })
    is JsonObject -> JsonObject(
        value.mapValues { (k, v) ->
            if (k == "targets" && v is JsonArray) JsonArray(v.map { expandTarget(it) }) else expandTargetsDeep(v)
        },
    )
    else -> value
}

private fun merge(base: JsonObject, overrides: JsonObject): JsonObject = JsonObject(base + overrides)

fun buildRule(base: JsonObject, overrides: JsonObject = JsonObject(emptyMap())): JsonObject =
    merge(expandTargetsDeep(base).jsonObject, expandTargetsDeep(overrides).jsonObject)

fun buildSettings(base: JsonObject, overrides: JsonObject = JsonObject(emptyMap())): JsonObject = merge(base, overrides)

fun buildSession(overrides: JsonObject = JsonObject(emptyMap()), base: JsonObject = JsonObject(emptyMap())): JsonObject {
    val defaults = JsonObject(
        mapOf(
            "deviceId" to JsonPrimitive("dev-a"),
            "schemaVersion" to JsonPrimitive(1),
            "deleted" to JsonPrimitive(false),
            "updatedAt" to JsonPrimitive(0),
            "checkIns" to JsonArray(emptyList()),
            "startedAt" to JsonPrimitive(0),
        ),
    )
    return merge(merge(defaults, base), overrides)
}

fun JsonElement?.optInt(): Int? = (this as? JsonPrimitive)?.takeIf { it !is JsonNull }?.int

fun JsonElement.asObject(): JsonObject = jsonObject
fun JsonElement.asArray(): JsonArray = jsonArray
fun JsonElement.str(): String = jsonPrimitive.content

/** 子集匹配,返回错误描述,匹配则返回 null。`null` 表示期望该字段不存在 */
fun subsetMismatch(expected: JsonElement, actual: JsonElement?, path: String = "$"): String? {
    if (expected is JsonNull) {
        return if (actual == null || actual is JsonNull) null else "$path: 期望不存在,实际为 $actual"
    }
    return when (expected) {
        is JsonArray -> {
            if (actual !is JsonArray) return "$path: 期望数组,实际为 $actual"
            if (expected.size != actual.size) return "$path: 数组长度不同,期望 ${expected.size},实际 ${actual.size}($actual)"
            for (i in expected.indices) {
                subsetMismatch(expected[i], actual[i], "$path[$i]")?.let { return it }
            }
            null
        }
        is JsonObject -> {
            if (actual !is JsonObject) return "$path: 期望对象,实际为 $actual"
            for ((k, v) in expected) {
                subsetMismatch(v, actual[k], "$path.$k")?.let { return it }
            }
            null
        }
        is JsonPrimitive -> {
            if (actual !is JsonPrimitive) return "$path: 期望 $expected,实际为 $actual"
            if (expected.isString == actual.isString && expected.content == actual.content) null else "$path: 期望 $expected,实际 $actual"
        }
    }
}

fun expectSubset(expected: JsonElement, actual: JsonElement, label: String = "") {
    val err = subsetMismatch(expected, actual)
    if (err != null) throw AssertionError(if (label.isEmpty()) err else "[$label] $err")
}
