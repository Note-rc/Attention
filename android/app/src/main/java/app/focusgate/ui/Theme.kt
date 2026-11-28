package app.focusgate.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ColorScheme
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Shapes
import androidx.compose.material3.Surface
import androidx.compose.material3.Typography
import androidx.compose.material3.darkColorScheme
import androidx.compose.material3.lightColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/*
 * 设计语言:平静专注。暖调的淡紫白底 + 靛蓝主色,药丸形控件,倒计时用等宽数字。
 * 令牌与 Chrome 扩展(extension/src/ui/theme.css)保持一致,浅色 / 深色跟随系统。
 */

private val LightScheme = lightColorScheme(
    primary = Color(0xFF4F46E5),
    onPrimary = Color.White,
    primaryContainer = Color(0xFFECEBFF),
    onPrimaryContainer = Color(0xFF2B2670),
    secondary = Color(0xFF6A6985),
    onSecondary = Color.White,
    secondaryContainer = Color(0xFFEEEEF6),
    onSecondaryContainer = Color(0xFF1B1A33),
    tertiary = Color(0xFF0B7A4B),
    onTertiary = Color.White,
    background = Color(0xFFF5F5FA),
    onBackground = Color(0xFF1B1A33),
    surface = Color.White,
    onSurface = Color(0xFF1B1A33),
    surfaceVariant = Color(0xFFEEEEF6),
    onSurfaceVariant = Color(0xFF6A6985),
    surfaceTint = Color(0xFF4F46E5),
    inverseSurface = Color(0xFF1B1A33),
    inverseOnSurface = Color(0xFFF5F5FA),
    inversePrimary = Color(0xFFB9B5FF),
    error = Color(0xFFC8223F),
    onError = Color.White,
    errorContainer = Color(0xFFFDEAEE),
    onErrorContainer = Color(0xFF8A1228),
    outline = Color(0xFFD3D2E4),
    outlineVariant = Color(0xFFE5E4F0),
    scrim = Color(0xFF0E0C28),
    surfaceBright = Color.White,
    surfaceDim = Color(0xFFE9E8F2),
    surfaceContainerLowest = Color.White,
    surfaceContainerLow = Color(0xFFFAFAFD),
    surfaceContainer = Color(0xFFF3F3F9),
    surfaceContainerHigh = Color(0xFFEEEEF6),
    surfaceContainerHighest = Color(0xFFE8E8F1),
)

private val DarkScheme = darkColorScheme(
    primary = Color(0xFF8B85FF),
    onPrimary = Color(0xFF0F0D2E),
    primaryContainer = Color(0xFF24224F),
    onPrimaryContainer = Color(0xFFDCDAFF),
    secondary = Color(0xFF9D9CBB),
    onSecondary = Color(0xFF0F0D2E),
    secondaryContainer = Color(0xFF1D1D34),
    onSecondaryContainer = Color(0xFFECEBFA),
    tertiary = Color(0xFF4FD69C),
    onTertiary = Color(0xFF06261A),
    background = Color(0xFF0C0C18),
    onBackground = Color(0xFFECEBFA),
    surface = Color(0xFF151527),
    onSurface = Color(0xFFECEBFA),
    surfaceVariant = Color(0xFF1D1D34),
    onSurfaceVariant = Color(0xFF9D9CBB),
    surfaceTint = Color(0xFF8B85FF),
    inverseSurface = Color(0xFFECEBFA),
    inverseOnSurface = Color(0xFF0C0C18),
    inversePrimary = Color(0xFF4F46E5),
    error = Color(0xFFFF7A90),
    onError = Color(0xFF3A0A14),
    errorContainer = Color(0xFF3A1B26),
    onErrorContainer = Color(0xFFFFB3C0),
    outline = Color(0xFF36365A),
    outlineVariant = Color(0xFF26263F),
    scrim = Color(0xFF000000),
    surfaceBright = Color(0xFF2A2A47),
    surfaceDim = Color(0xFF0C0C18),
    surfaceContainerLowest = Color(0xFF0C0C18),
    surfaceContainerLow = Color(0xFF121224),
    surfaceContainer = Color(0xFF1A1A30),
    surfaceContainerHigh = Color(0xFF202039),
    surfaceContainerHighest = Color(0xFF2A2A47),
)

/**
 * ok: 成功色(文字、图标)
 * okSoft: 成功色的浅底
 * warn: 警示色(文字、图标)
 * warnSoft: 警示色的浅底
 * danger: 危险色(文字、图标)
 * dangerSoft: 危险色的浅底
 * thumb: 分段选择里被选中的那一块的底色
 * glowA: 页面背景左上角的光晕
 * glowB: 页面背景右下角的光晕
 */
@Immutable
class FocusColors(
    val ok: Color,
    val okSoft: Color,
    val warn: Color,
    val warnSoft: Color,
    val danger: Color,
    val dangerSoft: Color,
    val thumb: Color,
    val glowA: Color,
    val glowB: Color,
)

private val LightFocus = FocusColors(
    ok = Color(0xFF0B7A4B),
    okSoft = Color(0xFFE2F5EC),
    warn = Color(0xFF8F5408),
    warnSoft = Color(0xFFFFF2D9),
    danger = Color(0xFFC8223F),
    dangerSoft = Color(0xFFFDEAEE),
    thumb = Color.White,
    glowA = Color(0x24635BFF),
    glowB = Color(0x1A38BDF8),
)

private val DarkFocus = FocusColors(
    ok = Color(0xFF4FD69C),
    okSoft = Color(0xFF12302A),
    warn = Color(0xFFF2BB5E),
    warnSoft = Color(0xFF3A2C12),
    danger = Color(0xFFFF7A90),
    dangerSoft = Color(0xFF3A1B26),
    thumb = Color(0xFF2E2E50),
    glowA = Color(0x297C75FF),
    glowB = Color(0x1238BDF8),
)

private val LocalFocusColors = staticCompositionLocalOf { LightFocus }

/** 取当前主题的语义色(成功 / 警示 / 危险等) */
val MaterialTheme.focus: FocusColors
    @Composable
    @ReadOnlyComposable
    get() = LocalFocusColors.current

private val FocusShapes = Shapes(
    extraSmall = RoundedCornerShape(8.dp),
    small = RoundedCornerShape(12.dp),
    medium = RoundedCornerShape(16.dp),
    large = RoundedCornerShape(24.dp),
    extraLarge = RoundedCornerShape(28.dp),
)

private val BaseType = Typography()

private val FocusTypography = Typography(
    headlineLarge = BaseType.headlineLarge.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp),
    headlineMedium = BaseType.headlineMedium.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.5).sp),
    headlineSmall = BaseType.headlineSmall.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.3).sp),
    titleLarge = BaseType.titleLarge.copy(fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp),
    titleMedium = BaseType.titleMedium.copy(fontWeight = FontWeight.SemiBold),
    titleSmall = BaseType.titleSmall.copy(fontWeight = FontWeight.SemiBold),
    labelLarge = BaseType.labelLarge.copy(fontWeight = FontWeight.SemiBold),
    labelMedium = BaseType.labelMedium.copy(fontWeight = FontWeight.Medium),
    bodyMedium = BaseType.bodyMedium.copy(lineHeight = 22.sp),
    bodySmall = BaseType.bodySmall.copy(lineHeight = 18.sp),
)

/** 倒计时、统计数字用的等宽数字样式,使用时再指定 fontSize */
val CountdownTextStyle = TextStyle(
    fontFamily = FontFamily.Monospace,
    fontWeight = FontWeight.SemiBold,
    letterSpacing = (-1).sp,
    fontFeatureSettings = "tnum",
)

/** 页面底:纯色底 + 左上、右下两团淡淡的光晕,让大面积留白不显得空 */
@Composable
fun FocusBackdrop(modifier: Modifier = Modifier, content: @Composable BoxScope.() -> Unit) {
    val focus = MaterialTheme.focus
    Box(
        modifier
            .fillMaxSize()
            .background(MaterialTheme.colorScheme.background)
            .drawBehind {
                drawRect(
                    Brush.radialGradient(
                        listOf(focus.glowA, Color.Transparent),
                        center = Offset(size.width * 0.12f, -size.height * 0.04f),
                        radius = size.maxDimension * 0.85f,
                    ),
                )
                drawRect(
                    Brush.radialGradient(
                        listOf(focus.glowB, Color.Transparent),
                        center = Offset(size.width, size.height),
                        radius = size.maxDimension * 0.75f,
                    ),
                )
            },
        content = content,
    )
}

@Composable
fun FocusTheme(darkTheme: Boolean = isSystemInDarkTheme(), content: @Composable () -> Unit) {
    val scheme: ColorScheme = if (darkTheme) DarkScheme else LightScheme
    CompositionLocalProvider(LocalFocusColors provides if (darkTheme) DarkFocus else LightFocus) {
        MaterialTheme(colorScheme = scheme, shapes = FocusShapes, typography = FocusTypography) {
            FocusBackdrop {
                // Surface 负责提供默认文字色(深色模式下不能让文字落到黑色上)
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = Color.Transparent,
                    contentColor = MaterialTheme.colorScheme.onBackground,
                    content = content,
                )
            }
        }
    }
}
