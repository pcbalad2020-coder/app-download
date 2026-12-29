package com.example.download

import android.content.Intent
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "download/background_playback"
        ).setMethodCallHandler { call, result ->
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
                "stop" -> {
                    stopService(Intent(this, BackgroundPlaybackService::class.java))
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }
}
