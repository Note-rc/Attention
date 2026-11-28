package app.focusgate.engine

import app.focusgate.core.CheckInAnswer
import app.focusgate.core.SessionMode
import app.focusgate.core.SessionStatus
import app.focusgate.core.resolveRuleForPackage
import app.focusgate.data.AppState

/** 角标显示的倒计时含义 */
enum class BadgeKind {
    /** 时间控制:距离到期还剩多久 */
    TIME_LEFT,

    /** 计划目标:距离下一次询问还有多久 */
    NEXT_CHECK_IN,

    /** 计划目标:询问已弹出,等待回答 */
    AWAITING,
}

/**
 * ruleId: 规则 ID
 * ruleName: 规则名称
 * kind: 倒计时含义
 * targetAt: 倒计时的目标时间戳,AWAITING 时为空
 * goalText: 计划目标的目标文本
 */
data class Badge(
    val ruleId: String,
    val ruleName: String,
    val kind: BadgeKind,
    val targetAt: Long?,
    val goalText: String?,
)

/**
 * ruleId: 规则 ID
 * ruleName: 规则名称
 * goalText: 本次目标
 * awaitingSince: 询问弹出的时间戳
 * notYetStreak: 连续“还没完成”的次数
 * maxNotDoneCount: 升级提醒的阈值
 */
data class Prompt(
    val ruleId: String,
    val ruleName: String,
    val goalText: String,
    val awaitingSince: Long,
    val notYetStreak: Int,
    val maxNotDoneCount: Int,
)

/**
 * badge: 常驻角标,前台是受控应用且有进行中的会话时显示
 * prompt: 目标询问卡片,正在等待回答时显示
 */
data class OverlayModel(
    val badge: Badge,
    val prompt: Prompt?,
)

/**
 * 根据状态和前台应用推导浮层该显示什么,纯函数。
 * 前台不是受控应用、或该规则没有进行中的会话时返回空。
 */
fun overlayModelFor(state: AppState, foregroundPackage: String?, isProtected: (String) -> Boolean): OverlayModel? {
    if (foregroundPackage == null || isProtected(foregroundPackage)) return null
    val rule = resolveRuleForPackage(state.rules, foregroundPackage) ?: return null
    val s = state.runtime[rule.id]?.session ?: return null
    if (s.status != SessionStatus.ACTIVE) return null

    if (s.mode == SessionMode.TIME) {
        return OverlayModel(Badge(rule.id, rule.name, BadgeKind.TIME_LEFT, s.deadlineAt, null), null)
    }

    val awaiting = s.awaitingAnswerSince
    val goal = s.goalText ?: ""
    if (awaiting == null) {
        return OverlayModel(Badge(rule.id, rule.name, BadgeKind.NEXT_CHECK_IN, s.nextCheckInAt, goal), null)
    }
    val streak = s.checkIns.takeLastWhile { it.answer == CheckInAnswer.NOT_YET }.size
    return OverlayModel(
        Badge(rule.id, rule.name, BadgeKind.AWAITING, null, goal),
        Prompt(rule.id, rule.name, goal, awaiting, streak, rule.maxNotDoneCount),
    )
}
