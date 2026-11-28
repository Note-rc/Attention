package app.focusgate.overlay

import android.accessibilityservice.AccessibilityService
import android.annotation.SuppressLint
import android.content.Context
import android.content.res.Configuration
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Handler
import android.os.Looper
import android.util.TypedValue
import android.view.Gravity
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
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
import app.focusgate.platform.ProtectedPackages
import app.focusgate.ui.formatCountdown
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject

/** 卡片按钮:文案、是否主按钮、点击动作 */
private data class Btn(val text: String, val primary: Boolean, val action: () -> Unit)

private const val BUTTON_TAG = "focusgate-button"
private const val TITLE_TAG = "focusgate-title"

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
 * 浮层控制器:前台是受控应用且有进行中的会话时,在它上方显示倒计时角标;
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
    private var cardView: View? = null
    private var cardKey: String? = null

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
            }.distinctUntilChanged().collect { render(it) }
        }
    }

    fun stop() {
        job?.cancel()
        handler.post {
            handler.removeCallbacksAndMessages(null)
            removeBadge()
            removeCard()
        }
    }

    /**
     * 以 JSON 描述浮层当前内容(角标文字、卡片标题、按钮的屏幕坐标),供调试版的端到端测试读取。
     * 无障碍覆盖窗口不会出现在 uiautomator 的导出里,所以需要自己报告。
     */
    suspend fun describe(): String = withContext(Dispatchers.Main) {
        val buttons = mutableListOf<String>()
        val card = cardView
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
            setTextSize(TypedValue.COMPLEX_UNIT_SP, 13f)
            typeface = Typeface.DEFAULT_BOLD
            setPadding(dp(14), dp(8), dp(14), dp(8))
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
            x = dp(12)
            y = dp(56)
            title = "FocusGate:badge"
        }
        try {
            wm.addView(tv, params)
            badgeView = tv
        } catch (e: Exception) {
            badgeView = null
        }
    }

    private fun refreshBadgeText() {
        val badge = model?.badge ?: return
        val tv = badgeView ?: return
        val (text, warn) = badgeText(badge)
        tv.text = text
        tv.background = badgeBackground(warn)
    }

    private fun badgeText(badge: Badge): Pair<String, Boolean> = when (badge.kind) {
        BadgeKind.TIME_LEFT -> {
            val left = (badge.targetAt ?: 0) - clock.now()
            "剩余 ${formatCountdown(left)}" to (left < 60_000)
        }
        BadgeKind.NEXT_CHECK_IN -> {
            val left = (badge.targetAt ?: 0) - clock.now()
            "${shorten(badge.goalText)}· ${formatCountdown(left)} 后询问" to false
        }
        BadgeKind.AWAITING -> "${shorten(badge.goalText)}· 等你回答" to false
    }

    private fun shorten(goal: String?): String {
        val g = goal.orEmpty().trim()
        if (g.isEmpty()) return ""
        return if (g.length > 8) g.take(8) + "… " else "$g "
    }

    private fun removeBadge() {
        badgeView?.let { runCatching { wm.removeView(it) } }
        badgeView = null
    }

    // ---------------------------------------------------------------- 卡片

    private fun cardParams() = WindowManager.LayoutParams(
        ViewGroup.LayoutParams.MATCH_PARENT,
        ViewGroup.LayoutParams.MATCH_PARENT,
        WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
        WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_LAYOUT_IN_SCREEN,
        PixelFormat.TRANSLUCENT,
    ).apply { title = "FocusGate:card" }

    private fun removeCard() {
        cardView?.let { runCatching { wm.removeView(it) } }
        cardView = null
        cardKey = null
    }

    private fun buildPromptCard(prompt: Prompt): View = card(
        title = "目标完成了吗?",
        goal = prompt.goalText,
        tip = if (prompt.notYetStreak > 0) "已经连续 ${prompt.notYetStreak} 次还没完成,还差 ${maxOf(0, prompt.maxNotDoneCount - prompt.notYetStreak)} 次会提醒你离开。" else null,
        buttons = listOf(
            Btn("完成了", true) { answer(prompt.ruleId, CheckInAnswer.DONE, prompt) },
            Btn("还没", false) { answer(prompt.ruleId, CheckInAnswer.NOT_YET, prompt) },
            Btn("放弃", false) { answer(prompt.ruleId, CheckInAnswer.GIVE_UP, prompt) },
        ),
    )

    private fun buildSuggestCard(badge: Badge): View = card(
        title = "要不要先离开?",
        goal = badge.goalText,
        tip = "已经连续 $suggestStreak 次还没完成了。建议先离开,换个时间再来;留下的话,询问会更频繁。",
        buttons = listOf(
            Btn("结束并离开", true) {
                scope.launch { engine.finish(badge.ruleId, FinishAnswer.GIVE_UP, leave = true) }
            },
            Btn("继续", false) {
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
    private fun card(title: String, goal: String?, tip: String?, buttons: List<Btn>): View {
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
                    for (i in 0 until row.childCount) row.getChildAt(i).isEnabled = false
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

    /** 角标底:半透明深色圆角药丸 + 一圈细白边;最后一分钟换成警示色 */
    private fun badgeBackground(warn: Boolean): GradientDrawable {
        val pal = palette()
        return rounded(if (warn) pal.warn else pal.glass, dp(22)).apply { setStroke(dp(1), 0x26FFFFFF) }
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
