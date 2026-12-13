package app.focusgate.core

import kotlinx.serialization.json.Json

// 常量,与 docs/spec/data-model.md 保持一致。

const val SCHEMA_VERSION = 1
const val MINUTE_MS = 60_000L
const val DAY_MS = 86_400_000L

const val GOAL_MIN_LENGTH = 2
val CHECKIN_OPTIONS_MIN = listOf(5, 10, 15, 30)
const val CHECKIN_REPROMPT_MS = 120_000L
const val ESCALATE_MIN_INTERVAL_MIN = 1
const val EMERGENCY_UNLOCK_MIN = 5

/** 跨端兼容的默认离开宽限秒数;Android 运行时不使用它,改用 [AWAY_CLOSE_GRACE_MS] */
const val DEFAULT_GRACE_LEAVE_SEC = 600

/**
 * Android:目标被“收起”(回到桌面、熄屏、锁屏)后会话保留的分钟数,连续超过它没回来,会话就结束。
 * 切到别的应用只算后台,会话一直保留
 */
const val AWAY_CLOSE_GRACE_MIN = 3
const val AWAY_CLOSE_GRACE_MS = AWAY_CLOSE_GRACE_MIN * MINUTE_MS

/** 各绕过强度每天允许的紧急解锁次数 */
fun emergencyLimitPerDay(strictness: Strictness): Int = when (strictness) {
    Strictness.NONE -> 0
    Strictness.FRICTION -> 1
    Strictness.RELAXED -> 3
}

/** 全应用统一的 JSON 配置:与 Chrome 端导出格式互通,忽略未知字段,空值不写出 */
val FocusJson: Json = Json {
    ignoreUnknownKeys = true
    explicitNulls = false
    encodeDefaults = true
    isLenient = false
}

/** 导出文件用的带缩进 JSON */
val FocusJsonPretty: Json = Json(from = FocusJson) { prettyPrint = true }

/**
 * 创建带默认值的新规则
 * id: 规则 ID
 * deviceId: 当前设备标识
 * now: 当前时间戳
 * name: 规则名称,界面可以按当前语言传入
 */
fun createDefaultRule(id: String, deviceId: String, now: Long, name: String = "新规则"): GuardRule = GuardRule(
    id = id,
    name = name,
    graceLeaveSec = DEFAULT_GRACE_LEAVE_SEC,
    deviceId = deviceId,
    updatedAt = now,
)

/**
 * 创建带默认值的全局设置
 * deviceId: 当前设备标识
 * now: 当前时间戳
 */
fun createDefaultSettings(deviceId: String, now: Long): Settings = Settings(
    deviceId = deviceId,
    updatedAt = now,
)
