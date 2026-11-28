package app.focusgate

import android.content.Context
import androidx.annotation.StringRes

/**
 * 取界面文案。不在 Composable 里的代码(格式化函数、浮层、通知)用它读字符串资源,
 * 语言跟随系统(Android 13 以上也可以单独给本应用选语言),资源在 res/values(英文)和 res/values-zh(中文)里。
 */
object Str {
    private lateinit var app: Context

    /** 在 Application 启动时调用一次 */
    fun init(context: Context) {
        app = context.applicationContext
    }

    /** 取文案,args 按 %1$s、%1$d 这样带序号的占位符顺序替换 */
    fun get(@StringRes id: Int, vararg args: Any): String = app.getString(id, *args)
}
