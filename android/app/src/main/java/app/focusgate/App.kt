package app.focusgate

import android.app.Application
import android.content.pm.ApplicationInfo
import app.focusgate.engine.AppClock

class App : Application() {
    override fun onCreate() {
        super.onCreate()
        Str.init(this)
        // 调试版保留快进时间的偏移,方便端到端测试;正式版不读取
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) {
            AppClock.offsetMs = getSharedPreferences("debug", MODE_PRIVATE).getLong("clockOffsetMs", 0)
        }
        Graph.init(this)
    }
}
