package app.focusgate.data

import app.focusgate.core.FocusJson
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.jsonObject

// 旧版本留下的数据:限定时长功能已经移除,这类会话读取和导入时直接丢弃,不做迁移。
// 规则里多出来的旧字段(模式、时长档位、锁定、绕过强度等)由 FocusJson 忽略未知字段,
// 旧运行态里的锁定和紧急解锁计数也不再读取,旧规则读出来就是普通的目标规则。

private fun JsonObject.string(key: String): String? = (this[key] as? JsonPrimitive)?.takeIf { it !is JsonNull }?.contentOrNull

private fun JsonObject.isNumber(key: String): Boolean {
    val v = this[key] as? JsonPrimitive ?: return false
    return v !is JsonNull && !v.isString
}

/**
 * 是否是旧版本的会话:限定时长会话、超时被拦截的会话,
 * 以及缺少目标文本或询问时间的会话(新版本的会话都必须有目标)
 */
internal fun isLegacySession(element: JsonElement): Boolean {
    val o = element as? JsonObject ?: return false
    if (o.string("mode") == "time" || o.string("status") == "expired") return true
    return o.string("goalText") == null || !o.isNumber("checkInIntervalMin") || !o.isNumber("nextCheckInAt")
}

private fun dropLegacySessions(element: JsonElement?): JsonElement? {
    val list = element as? JsonArray ?: return element
    return JsonArray(list.filterNot { isLegacySession(it) })
}

/** 运行态只保留各规则进行中的新版本会话;锁定、紧急解锁计数等旧字段不再需要,没有会话的运行态整条丢弃 */
private fun dropLegacyRuntime(element: JsonElement?): JsonElement? {
    val map = element as? JsonObject ?: return element
    val out = LinkedHashMap<String, JsonElement>()
    for ((ruleId, value) in map) {
        val rt = value as? JsonObject
        if (rt == null) {
            out[ruleId] = value
            continue
        }
        val session = rt["session"]
        if (session == null || session is JsonNull || isLegacySession(session)) continue
        out[ruleId] = JsonObject(mapOf("ruleId" to (rt["ruleId"] ?: JsonPrimitive(ruleId)), "session" to session))
    }
    return JsonObject(out)
}

private fun JsonObject.replacing(key: String, value: JsonElement?): JsonObject =
    if (value == null || !containsKey(key)) this else JsonObject(this + (key to value))

/** 解析本地保存的状态,丢弃旧版本的时间类会话 */
fun decodeAppState(text: String): AppState {
    val root = FocusJson.parseToJsonElement(text).jsonObject
    val sanitized = root
        .replacing("sessions", dropLegacySessions(root["sessions"]))
        .replacing("runtime", dropLegacyRuntime(root["runtime"]))
    return FocusJson.decodeFromJsonElement(AppState.serializer(), sanitized)
}

/** 解析导入的 JSON,丢弃旧版本的时间类会话 */
fun decodeExportPayload(text: String): ExportPayload {
    val root = FocusJson.parseToJsonElement(text).jsonObject
    val sanitized = root.replacing("sessions", dropLegacySessions(root["sessions"]))
    return FocusJson.decodeFromJsonElement(ExportPayload.serializer(), sanitized)
}
