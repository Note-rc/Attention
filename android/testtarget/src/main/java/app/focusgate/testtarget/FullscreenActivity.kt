package app.focusgate.testtarget

import android.app.Activity
import android.net.Uri
import android.media.MediaPlayer
import android.os.Bundle
import android.util.Log
import android.view.View
import android.view.WindowManager
import android.widget.VideoView

/** 本地循环视频 + 沉浸式全屏:播放期间不操作页面,验证定时器无需新的窗口切换事件。 */
class FullscreenActivity : Activity() {
    private lateinit var video: VideoView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        @Suppress("DEPRECATION")
        window.decorView.systemUiVisibility = View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or
            View.SYSTEM_UI_FLAG_FULLSCREEN or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or
            View.SYSTEM_UI_FLAG_LAYOUT_STABLE
        video = VideoView(this).apply {
            setVideoURI(Uri.parse("android.resource://$packageName/${R.raw.test_video}"))
            setOnInfoListener { _, what, _ ->
                if (what == MediaPlayer.MEDIA_INFO_VIDEO_RENDERING_START) Log.i("FocusGateVideo", "VIDEO_RENDERING")
                false
            }
            setOnPreparedListener { player ->
                player.isLooping = true
                start()
            }
        }
        setContentView(video)
    }

    override fun onDestroy() {
        video.stopPlayback()
        super.onDestroy()
    }
}
