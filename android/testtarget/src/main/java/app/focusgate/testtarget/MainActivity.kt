package app.focusgate.testtarget

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

/** 端到端测试用的“被守门应用”首页:只显示一行固定文字和一个跳转按钮 */
class MainActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val layout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
        }
        layout.addView(TextView(this).apply {
            text = "TARGET-PAGE-A"
            textSize = 24f
        })
        layout.addView(Button(this).apply {
            text = "打开第二页"
            contentDescription = "open-second"
            setOnClickListener { startActivity(Intent(this@MainActivity, SecondActivity::class.java)) }
        })
        setContentView(layout)
        layout.addView(Button(this).apply {
            text = "播放全屏视频"
            setOnClickListener { startActivity(Intent(this@MainActivity, FullscreenActivity::class.java)) }
        })
    }
}
