package app.focusgate.core

// 目标的唯一键与归属查询。网站域名的规范化与匹配(web-target.md)只在 Chrome 端使用,
// Android 端目前只管理应用包名;已导入的 web 目标原样保留,不参与前台匹配。

/** 目标唯一键,与 Chrome 端格式一致 */
fun targetKey(target: GuardTarget): String = "${target.kind.wireName()}|${target.value}|${target.pathPrefix ?: ""}"

fun TargetKind.wireName(): String = when (this) {
    TargetKind.WEB -> "web"
    TargetKind.ANDROID -> "android"
    TargetKind.IOS -> "ios"
    TargetKind.HARMONY -> "harmony"
}

/** 参与匹配的规则:启用且未删除 */
fun isActiveRule(rule: GuardRule): Boolean = rule.enabled && !rule.deleted

/** 一个包名应归属哪条规则,没有则返回 null */
fun resolveRuleForPackage(rules: List<GuardRule>, packageName: String): GuardRule? =
    rules.firstOrNull { rule ->
        isActiveRule(rule) && rule.targets.any { it.kind == TargetKind.ANDROID && it.value == packageName }
    }

/** 候选目标已被哪条规则占用,没有则返回 null。已删除的规则不占用,被禁用的仍占用 */
fun findTargetOwner(rules: List<GuardRule>, candidate: GuardTarget, excludeRuleId: String? = null): GuardRule? {
    val key = targetKey(candidate)
    return rules.firstOrNull { rule ->
        !rule.deleted && rule.id != excludeRuleId && rule.targets.any { targetKey(it) == key }
    }
}
