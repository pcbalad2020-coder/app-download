package com.example.download

import android.content.Intent
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

internal object PlaybackControlBridge {
    @Volatile
    private var channel: MethodChannel? = null

    fun attach(value: MethodChannel) {
        channel = value
    }

    fun dispatch(action: String, positionMs: Long? = null) {
        Handler(Looper.getMainLooper()).post {
            val arguments = if (positionMs == null) {
                action
            } else {
                mapOf("action" to action, "positionMs" to positionMs)
            }
            channel?.invokeMethod("remoteAction", arguments)
        }
    }
}

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "download/background_playback"
        )
        PlaybackControlBridge.attach(channel)
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "downloadStart", "playbackStart", "start" -> {
                    val mode = when (call.method) {
                        "downloadStart" -> BackgroundPlaybackService.MODE_DOWNLOAD
                        else -> BackgroundPlaybackService.MODE_PLAYBACK
                    }
                    val title = call.argument<String>("title") ?: "نشاط يعمل في الخلفية"
                    val intent = Intent(this, BackgroundPlaybackService::class.java).apply {
                        putExtra(BackgroundPlaybackService.EXTRA_MODE, mode)
                        putExtra(BackgroundPlaybackService.EXTRA_TITLE, title)
                    }
                    ContextCompat.startForegroundService(this, intent)
                    result.success(true)
                }
                "playbackUpdate" -> {
                    BackgroundPlaybackService.updatePlayback(
                        this,
                        call.argument<String>("title") ?: "KM2 MUSIC",
                        call.argument<Boolean>("isPlaying") ?: false,
                        call.argument<Long>("positionMs") ?: 0L,
                        call.argument<Long>("durationMs") ?: 0L
                    )
                    result.success(true)
                }
                "downloadStop", "playbackStop" -> {
                    val mode = if (call.method == "downloadStop") {
                        BackgroundPlaybackService.MODE_DOWNLOAD
                    } else {
                        BackgroundPlaybackService.MODE_PLAYBACK
                    }
                    val intent = Intent(this, BackgroundPlaybackService::class.java).apply {
                        action = BackgroundPlaybackService.ACTION_STOP_MODE
                        putExtra(BackgroundPlaybackService.EXTRA_MODE, mode)
                    }
                    ContextCompat.startForegroundService(this, intent)
                    result.success(true)
                }
                "moveToBackground" -> {
                    moveTaskToBack(true)
                    result.success(true)
                }
                "stop" -> {
                    stopService(Intent(this, BackgroundPlaybackService::class.java))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
