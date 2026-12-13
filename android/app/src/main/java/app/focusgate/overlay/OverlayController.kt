package app.focusgate.overlay

import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import app.focusgate.R
import app.focusgate.Graph
import app.focusgate.Str
import app.focusgate.core.CheckInAnswer
import app.focusgate.core.FinishAnswer
import app.focusgate.engine.Badge
import app.focusgate.engine.BadgeKind
import app.focusgate.engine.Clock
import app.focusgate.engine.CmdResult
import app.focusgate.engine.Engine
import app.focusgate.engine.OverlayModel
import app.focusgate.engine.Prompt
import app.focusgate.engine.overlayModelFor
import app.focusgate.engine.guardFallbackNeeded
import app.focusgate.platform.ProtectedPackages
import app.focusgate.ui.BlockedActivity
import app.focusgate.ui.GateActivity
import app.focusgate.ui.formatCountdown
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** 卡片按钮:文案、是否主按钮、点击动作 */
private data class Btn(val text: String, val primary: Boolean, val action: () -> Unit)

private const val BUTTON_TAG = "focusgate-button"
private const val TITLE_TAG = "focusgate-title"

/** 角标的大致高度(dp),用来在状态栏里垂直居中 */
private const val BADGE_HEIGHT_DP = 18

/**
 * card: 卡片底色
 * ink: 主要文字色
 * muted: 次要文字色
 * primary: 主按钮底色
 * onPrimary: 主按钮文字色
 * soft: 次按钮底色
 * softText: 次按钮文字色
 * goalBg: 目标文字所在块的底色
 * tipBg: 提示条底色
 * tipText: 提示条文字色
 * scrim: 遮罩色
 * glass: 角标底色(半透明深色)
 * warn: 角标进入最后一分钟时的底色
 */
private class Palette(
    val card: Int,
    val ink: Int,
    val muted: Int,
    val primary: Int,
    val onPrimary: Int,
    val soft: Int,
    val softText: Int,
    val goalBg: Int,
    val tipBg: Int,
    val tipText: Int,
    val scrim: Int,
    val glass: Int,
    val warn: Int,
)

// 与 Compose 主题(ui/Theme.kt)、Chrome 扩展的配色保持一致
private val LightPalette = Palette(
    card = Color.WHITE,
    ink = 0xFF1B1A33.toInt(),
    muted = 0xFF6A6985.toInt(),
    primary = 0xFF4F46E5.toInt(),
    onPrimary = Color.WHITE,
    soft = 0xFFECEBFF.toInt(),
    softText = 0xFF4F46E5.toInt(),
    goalBg = 0xFFECEBFF.toInt(),
    tipBg = 0xFFFFF2D9.toInt(),
    tipText = 0xFF8F5408.toInt(),
    scrim = 0x990E0C28.toInt(),
    glass = 0xE0141330.toInt(),
    warn = 0xF0C8223F.toInt(),
)

private val DarkPalette = Palette(
    card = 0xFF151527.toInt(),
    ink = 0xFFECEBFA.toInt(),
    muted = 0xFF9D9CBB.toInt(),
    primary = 0xFF8B85FF.toInt(),
    onPrimary = 0xFF0F0D2E.toInt(),
    soft = 0xFF24224F.toInt(),
    softText = 0xFFB9B5FF.toInt(),
    goalBg = 0xFF24224F.toInt(),
    tipBg = 0xFF3A2C12.toInt(),
    tipText = 0xFFF2BB5E.toInt(),
    scrim = 0xB3000000.toInt(),
    glass = 0xE0141330.toInt(),
    warn = 0xF0D13A57.toInt(),
)

/**
 * 浮层控制器:前台是受控应用且有进行中的会话时,在状态栏位置显示一个只有倒计时的小角标(不可触摸,不挡应用);
 * 目标询问弹出时显示“完成了吗”卡片。用无障碍覆盖窗口和普通 View 实现,不依赖 Compose,
 * 也不需要“显示在其他应用上层”权限。
 *
 * 显示什么完全由引擎状态推导(overlayModelFor),控制器自己只保存“建议离开”这一个临时界面状态。
 */
class OverlayController(
    private val service: AccessibilityService,
    private val engine: Engine,
    private val clock: Clock,
    private val protectedPackages: ProtectedPackages,
    private val scope: CoroutineScope,
) {
    private val wm = service.getSystemService(Context.WINDOW_SERVICE) as WindowManager
    private val handler = Handler(Looper.getMainLooper())
    private var job: Job? = null

    private var model: OverlayModel? = null
    private var badgeView: TextView? = null
    private var badgeParams: WindowManager.LayoutParams? = null
    private var badgeLastWarn: Boolean? = null
    private var badgeLastNight: Boolean? = null
    private var cardView: View? = null
    private var cardKey: String? = null

    private data class GuardLaunch(val ruleId: String, val packageName: String, val blocked: Boolean)
    private var guardLaunch: GuardLaunch? = null
    private var guardReady = false
    private var guardView: View? = null
    private val guardCheck = Runnable {
        guardReady = true
        renderGuardFallback()
    }

    /** 回答“还没”触发建议离开后,在这条规则上显示建议卡片,值为连续未完成次数 */
    private var suggestLeaveRule: String? = null
    private var suggestStreak = 0

    private val ticker = object : Runnable {
        override fun run() {
            refreshBadgeText()
            handler.postDelayed(this, 1000)
        }
    }

    fun start() {
        job = scope.launch(Dispatchers.Main) {
            combine(engine.state, engine.foreground) { state, foreground ->
                state?.let { overlayModelFor(it, foreground, protectedPackages::isProtected) }
            }.collect {
                if (it != model) render(it)
                renderGuardFallback()
            }
        }
    }

    fun stop() {
        job?.cancel()
        handler.post {
            handler.removeCallbacksAndMessages(null)
            removeBadge()
            removeCard()
            clearGuardFallback()
        }
    }

    /** 全屏视频/厂商系统可能拒绝后台拉起 Activity;超过宽限期仍没显示就用无障碍窗口遮住目标应用。 */
    fun watchGuardLaunch(ruleId: String, packageName: String, blocked: Boolean) {
        val request = GuardLaunch(ruleId, packageName, blocked)
        if (guardLaunch == request) return
        clearGuardFallback()
        guardLaunch = request
        handler.postDelayed(guardCheck, 800)
    }

    fun clearGuardFallback() {
        handler.removeCallbacks(guardCheck)
        guardLaunch = null
        guardReady = false
        guardView?.let { runCatching { wm.removeView(it) } }
        guardView = null
    }

    private fun renderGuardFallback() {
        val request = guardLaunch ?: return
        if (!guardFallbackNeeded(engine.state.value, engine.foreground.value, request.ruleId, request.packageName) ||
            GateActivity.visibleRuleId == request.ruleId || BlockedActivity.visibleRuleId == request.ruleId
        ) {
            clearGuardFallback()
            return
        }
        if (!guardReady || guardView != null) return
        val rule = engine.state.value?.rules?.firstOrNull { it.id == request.ruleId } ?: return
        val view = card(
            title = if (request.blocked) Str.get(R.string.blocked_title_expired) else Str.get(R.string.gate_title, rule.name),
            goal = null,
            tip = Str.get(R.string.overlay_guard_tip),
            lockButtonsOnClick = false,
            buttons = listOf(
                Btn(Str.get(R.string.blocked_home), true) { Graph.platform.goHome() },
                Btn(Str.get(R.string.overlay_guard_open), false) {
                    // 用户点击覆盖窗口后主动打开完整页面,仍保留规则原有的时长/紧急解锁约束。
                    val cls = if (request.blocked) BlockedActivity::class.java else GateActivity::class.java
                    try {
                        service.startActivity(Intent(service, cls)
                            .putExtra(GateActivity.EXTRA_RULE_ID, request.ruleId)
                            .putExtra(GateActivity.EXTRA_PACKAGE, request.packageName)
                            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION))
                    } catch (e: Exception) {
                        Log.w("FocusGate", "打开守门页面失败", e)
                    }
                },
            ),
        )
        try {
            wm.addView(view, cardParams())
            guardView = view
        } catch (e: Exception) {
            Log.w("FocusGate", "显示守门兜底浮层失败", e)
        }
    }

    /**
     * 以 JSON 描述浮层当前内容(角标文字、卡片标题、按钮的屏幕坐标),供调试版的端到端测试读取。
     * 无障碍覆盖窗口不会出现在 uiautomator 的导出里,所以需要自己报告。
     */
    suspend fun describe(): String = withContext(Dispatchers.Main) {
        val buttons = mutableListOf<String>()
        val card = guardView ?: cardView
        var title: String? = null
        if (card is ViewGroup) {
            fun visit(v: View) {
                if (v is TextView && v.tag == BUTTON_TAG) {
                    val loc = IntArray(2)
                    v.getLocationOnScreen(loc)
                    buttons += """{"text":${JSONObject.quote(v.text.toString())},"x":${loc[0] + v.width / 2},"y":${loc[1] + v.height / 2}}"""
                } else if (v is TextView && v.tag == TITLE_TAG) {
                    title = v.text.toString()
                }
                if (v is ViewGroup) for (i in 0 until v.childCount) visit(v.getChildAt(i))
            }
            visit(card)
        }
        val badge = badgeView?.text?.toString()
        """{"badge":${badge?.let { JSONObject.quote(it) } ?: "null"},"card":${title?.let { JSONObject.quote(it) } ?: "null"},"buttons":[${buttons.joinToString(",")}]}"""
    }

    // ---------------------------------------------------------------- 渲染

    private fun render(next: OverlayModel?) {
        model = next
        if (next == null) {
            suggestLeaveRule = null
            handler.removeCallbacks(ticker)
            removeBadge()
            removeCard()
            return
        }

        ensureBadge()
        refreshBadgeText()
        handler.removeCallbacks(ticker)
        handler.postDelayed(ticker, 1000)

        val suggest = suggestLeaveRule == next.badge.ruleId
        val key = when {
            suggest -> "suggest:${next.badge.ruleId}"
            next.prompt != null -> "prompt:${next.prompt.ruleId}:${next.prompt.awaitingSince}"
            else -> null
        }
        if (key == cardKey) return
        removeCard()
        if (key == null) return
        cardKey = key
        cardView = if (suggest) buildSuggestCard(next.badge) else buildPromptCard(requireNotNull(next.prompt))
        try {
            wm.addView(cardView, cardParams())
        } catch (e: Exception) {
            cardView = null
            cardKey = null
        }
    }

    // ---------------------------------------------------------------- 角标

    private fun ensureBadge() {
        if (badgeView != null) return
        val tv = TextView(service).apply {
            setTextColor(Color.WHITE)
            // 只显示倒计时:字小、半透明、不可触摸,放在状态栏那一条里,不挡住应用本身的任何控件
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 11f)
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            gravity = Gravity.CENTER
            includeFontPadding = false
            setPadding(dp(7), dp(2), dp(7), dp(2))
            background = badgeBackground(false)
        }
        val params = WindowManager.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
            PixelFormat.TRANSLUCENT,
        ).apply {
            gravity = Gravity.TOP or Gravity.END
            title = "Attention:badge"
        }
        placeBadge(params)
        try {
            wm.addView(tv, params)
            badgeView = tv
            badgeParams = params
            badgeLastWarn = false
            badgeLastNight = isNightMode()
        } catch (e: Exception) {
            badgeView = null
            badgeParams = null
        }
    }

    /** 避开右侧的系统图标与刘海/挖孔安全区,竖直方向在状态栏中间 */
    private fun placeBadge(params: WindowManager.LayoutParams) {
        params.x = dp(104) + rightCutoutInset()
        params.y = maxOf(0, (statusBarHeight() - dp(BADGE_HEIGHT_DP)) / 2)
    }

    /**
     * 屏幕旋转、折叠屏展开折叠或字体 / 显示大小变化后,状态栏高度和挖孔安全区都会变,
     * 重新计算角标位置并刷新配色(深浅色模式也可能同时切换)。
     */
    fun onConfigurationChanged() {
        handler.post {
            val tv = badgeView ?: return@post
            val params = badgeParams ?: return@post
            placeBadge(params)
            runCatching { wm.updateViewLayout(tv, params) }
            badgeLastWarn = null
            refreshBadgeText()
        }
    }

    private fun refreshBadgeText() {
        val badge = model?.badge ?: return
        val tv = badgeView ?: return
        val (text, warn) = badgeText(badge)
        tv.text = text
        val night = isNightMode()
        if (badgeLastWarn != warn || badgeLastNight != night) {
            tv.background = badgeBackground(warn)
            badgeLastWarn = warn
            badgeLastNight = night
        }
        // 询问卡片弹出时角标没有意义(卡片本身就在问),隐藏掉
        tv.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
    }

    /** 角标内容只有一个倒计时(mm:ss);最后一分钟换成警示色。等待回答时为空,角标隐藏 */
    private fun badgeText(badge: Badge): Pair<String, Boolean> = when (badge.kind) {
        BadgeKind.TIME_LEFT -> {
            val left = (badge.targetAt ?: 0) - clock.now()
            formatCountdown(left) to (left < 60_000)
        }
        BadgeKind.NEXT_CHECK_IN -> formatCountdown((badge.targetAt ?: 0) - clock.now()) to false
        BadgeKind.AWAITING -> "" to false
    }

    /**
     * 状态栏高度:API 30+ 优先走 WindowInsets,更低版本或读取失败(部分 ROM 在服务上下文里取窗口度量会抛异常或返回 0)
     * 时退回系统 dimen
     */
    private fun statusBarHeight(): Int {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val top = runCatching {
                wm.currentWindowMetrics.windowInsets.getInsetsIgnoringVisibility(WindowInsets.Type.statusBars()).top
            }.getOrDefault(0)
            if (top > 0) return top
        }
        val id = service.resources.getIdentifier("status_bar_height", "dimen", "android")
        return if (id > 0) service.resources.getDimensionPixelSize(id) else dp(24)
    }

    /** 横屏或右侧挖孔屏下的安全边距(API 30+),其他情况或读取失败时为 0 */
    private fun rightCutoutInset(): Int {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return 0
        return runCatching { wm.currentWindowMetrics.windowInsets.displayCutout?.safeInsetRight }.getOrNull() ?: 0
    }

    private fun isNightMode(): Boolean =
        (service.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK) == Configuration.UI_MODE_NIGHT_YES

    private fun removeBadge() {
        badgeView?.let { runCatching { wm.removeView(it) } }
        badgeView = null
        badgeParams = null
        badgeLastWarn = null
        badgeLastNight = null
    }

    // ---------------------------------------------------------------- 卡片

    private fun cardParams() = WindowManager.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
        PixelFormat.TRANSLUCENT,
    ).apply { title = "Attention:card" }

    private fun removeCard() {
        cardView?.let { runCatching { wm.removeView(it) } }
        cardView = null
        cardKey = null
    }

    private fun buildPromptCard(prompt: Prompt): View = card(
        title = Str.get(R.string.overlay_title),
        goal = prompt.goalText,
        tip = if (prompt.notYetStreak > 0) Str.get(R.string.overlay_tip_streak, prompt.notYetStreak, maxOf(0, prompt.maxNotDoneCount - prompt.notYetStreak)) else null,
        buttons = listOf(
            Btn(Str.get(R.string.overlay_done), true) { answer(prompt.ruleId, CheckInAnswer.DONE, prompt) },
            Btn(Str.get(R.string.overlay_not_yet), false) { answer(prompt.ruleId, CheckInAnswer.NOT_YET, prompt) },
            Btn(Str.get(R.string.overlay_give_up), false) { answer(prompt.ruleId, CheckInAnswer.GIVE_UP, prompt) },
        ),
    )

    private fun buildSuggestCard(badge: Badge): View = card(
        title = Str.get(R.string.overlay_leave_title),
        goal = badge.goalText,
        tip = Str.get(R.string.overlay_leave_tip, suggestStreak),
        buttons = listOf(
            Btn(Str.get(R.string.overlay_leave), true) {
                scope.launch { engine.finish(badge.ruleId, FinishAnswer.GIVE_UP, leave = true) }
            },
            Btn(Str.get(R.string.overlay_stay), false) {
                suggestLeaveRule = null
                render(model)
            },
        ),
    )

    private fun answer(ruleId: String, answer: CheckInAnswer, prompt: Prompt) {
        scope.launch {
            val result = engine.answer(ruleId, answer)
            if (result is CmdResult.Ok && result.suggestLeave) {
                withContext(Dispatchers.Main) {
                    suggestLeaveRule = ruleId
                    suggestStreak = prompt.notYetStreak + 1
                    render(model)
                }
            }
        }
    }

    /** 半透明遮罩 + 居中的圆角卡片,遮罩会拦截触摸,回答之前无法操作下面的应用 */
    @SuppressLint("SetTextI18n")
    private fun card(title: String, goal: String?, tip: String?, buttons: List<Btn>, lockButtonsOnClick: Boolean = true): View {
        val pal = palette()
        val scrim = FrameLayout(service).apply { setBackgroundColor(pal.scrim) }
        val box = LinearLayout(service).apply {
            orientation = LinearLayout.VERTICAL
            background = rounded(pal.card, dp(28)).apply { setStroke(dp(1), withAlpha(pal.ink, 0x14)) }
            setPadding(dp(24), dp(26), dp(24), dp(22))
        }
        box.addView(label(title, 20f, pal.ink, bold = true).apply { tag = TITLE_TAG })
        if (!goal.isNullOrBlank()) {
            box.addView(
                label("“$goal”", 16f, pal.ink, bold = true).apply {
                    background = rounded(pal.goalBg, dp(14))
                    setPadding(dp(16), dp(12), dp(16), dp(12))
                },
                topMargined(14),
            )
        }
        if (tip != null) {
            box.addView(
                label(tip, 13f, pal.tipText).apply {
                    background = rounded(pal.tipBg, dp(14))
                    setPadding(dp(14), dp(10), dp(14), dp(10))
                },
                topMargined(12),
            )
        }
        val row = LinearLayout(service).apply {
            orientation = LinearLayout.HORIZONTAL
            setPadding(0, dp(22), 0, 0)
        }
        buttons.forEach { (text, primary, action) ->
            val b = label(text, 15f, if (primary) pal.onPrimary else pal.softText, bold = true).apply {
                gravity = Gravity.CENTER
                tag = BUTTON_TAG
                background = rounded(if (primary) pal.primary else pal.soft, dp(26))
                setPadding(dp(8), dp(14), dp(8), dp(14))
                setOnClickListener {
                    // 防止连点:点过之后整行按钮不可用,状态变化会重绘整张卡片
                    if (lockButtonsOnClick) for (i in 0 until row.childCount) row.getChildAt(i).isEnabled = false
                    action()
                }
            }
            row.addView(b, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f).apply { marginEnd = dp(8) })
        }
        if (row.childCount > 0) (row.getChildAt(row.childCount - 1).layoutParams as LinearLayout.LayoutParams).marginEnd = 0
        box.addView(row)
        scrim.addView(
            box,
            FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER).apply {
                marginStart = dp(24)
                marginEnd = dp(24)
            },
        )
        return scrim
    }

    /** 当前是否深色模式,按无障碍服务所在的系统配置判断 */
    private fun palette(): Palette {
        val night = service.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK
        return if (night == Configuration.UI_MODE_NIGHT_YES) DarkPalette else LightPalette
    }

    /** 角标底:半透明深色小圆角;最后一分钟换成警示色 */
    private fun badgeBackground(warn: Boolean): GradientDrawable {
        val pal = palette()
        return rounded(withAlpha(if (warn) pal.warn else pal.glass, if (warn) 0xE6 else 0xB8), dp(9))
    }

    private fun withAlpha(color: Int, alpha: Int): Int = (color and 0x00FFFFFF) or (alpha shl 24)

    private fun topMargined(topDp: Int) = LinearLayout.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.WRAP_CONTENT,
    ).apply { topMargin = dp(topDp) }

    private fun label(text: String, sp: Float, color: Int, bold: Boolean = false) = TextView(service).apply {
        this.text = text
        setTextSize(TypedValue.COMPLEX_UNIT_SP, sp)
        setTextColor(color)
        if (bold) typeface = Typeface.DEFAULT_BOLD
    }

    private fun rounded(color: Int, radius: Int) = GradientDrawable().apply {
        setColor(color)
        cornerRadius = radius.toFloat()
    }

    private fun dp(value: Int): Int = (value * service.resources.displayMetrics.density).toInt()
}
