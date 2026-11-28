package app.focusgate.testtarget

import android.app.Activity
import android.os.Bundle
import android.view.Gravity
import android.widget.TextView

/** 同一应用内的第二个页面,用来验证应用内跳转不会重复弹出守门页 */
class SecondActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setContentView(TextView(this).apply {
            text = "TARGET-PAGE-B"
            textSize = 24f
            gravity = Gravity.CENTER
        })
    }
}
