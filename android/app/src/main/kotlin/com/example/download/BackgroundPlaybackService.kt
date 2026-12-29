package com.example.download

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

class BackgroundPlaybackService : Service() {
    companion object {
        const val EXTRA_TITLE = "title"
        const val EXTRA_MODE = "mode"
        const val ACTION_STOP_MODE = "stop_mode"
        const val MODE_DOWNLOAD = "download"
        const val MODE_PLAYBACK = "playback"
        const val CHANNEL_ID = "background_activity"
        const val NOTIFICATION_ID = 1001
    }

    private val activeModes = mutableSetOf<String>()
    private var title = "نشاط يعمل في الخلفية"
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onCreate() {
        super.onCreate()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "التنزيل والتشغيل في الخلفية",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "يبقي التنزيل أو تشغيل الفيديو مستمرًا في الخلفية"
                setSound(null, null)
            }
            getSystemService(NotificationManager::class.java)
                .createNotificationChannel(channel)
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        val mode = intent?.getStringExtra(EXTRA_MODE) ?: MODE_PLAYBACK
        if (intent?.action == ACTION_STOP_MODE) {
            activeModes.remove(mode)
        } else {
            activeModes.add(mode)
            title = intent?.getStringExtra(EXTRA_TITLE) ?: title
        }

        if (activeModes.isEmpty()) {
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
            return START_NOT_STICKY
        }

        updateWakeLock()
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            var serviceType = 0
            if (MODE_DOWNLOAD in activeModes) {
                serviceType = serviceType or ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            }
            if (MODE_PLAYBACK in activeModes) {
                serviceType = serviceType or ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
            }
            startForeground(NOTIFICATION_ID, notification, serviceType)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        return START_STICKY
    }

    private fun updateWakeLock() {
        if (MODE_DOWNLOAD in activeModes || MODE_PLAYBACK in activeModes) {
            val lock = wakeLock ?: (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "$packageName:background_activity")
                .also { wakeLock = it }
            if (!lock.isHeld) lock.acquire()
        } else {
            releaseWakeLock()
        }
    }

    private fun releaseWakeLock() {
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)?.apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or
                (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                    PendingIntent.FLAG_IMMUTABLE else 0)
        )
        val text = when {
            MODE_DOWNLOAD in activeModes && MODE_PLAYBACK in activeModes ->
                "التنزيل وتشغيل الفيديو مستمران"
            MODE_DOWNLOAD in activeModes -> "التنزيل مستمر في الخلفية"
            else -> "تشغيل الفيديو مستمر في الخلفية"
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentIntent(pendingIntent)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .build()
    }

    override fun onDestroy() {
        releaseWakeLock()
        stopForeground(STOP_FOREGROUND_REMOVE)
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
