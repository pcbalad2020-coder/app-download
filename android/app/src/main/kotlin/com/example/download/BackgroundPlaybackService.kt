package com.example.download

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.support.v4.media.MediaMetadataCompat
import android.support.v4.media.session.MediaSessionCompat
import android.support.v4.media.session.PlaybackStateCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import androidx.media.app.NotificationCompat.MediaStyle

class BackgroundPlaybackService : Service() {
    companion object {
        const val EXTRA_TITLE = "title"
        const val EXTRA_MODE = "mode"
        const val EXTRA_PLAYING = "is_playing"
        const val EXTRA_POSITION_MS = "position_ms"
        const val EXTRA_DURATION_MS = "duration_ms"
        const val ACTION_STOP_MODE = "stop_mode"
        const val ACTION_PLAY = "media_play"
        const val ACTION_PAUSE = "media_pause"
        const val ACTION_PREVIOUS = "media_previous"
        const val ACTION_NEXT = "media_next"
        const val MODE_DOWNLOAD = "download"
        const val MODE_PLAYBACK = "playback"
        const val CHANNEL_ID = "background_activity"
        const val NOTIFICATION_ID = 1001

        @Volatile
        private var runningService: BackgroundPlaybackService? = null

        fun updatePlayback(
            context: Context,
            title: String,
            isPlaying: Boolean,
            positionMs: Long,
            durationMs: Long
        ) {
            val service = runningService
            if (service != null) {
                service.applyPlaybackUpdate(title, isPlaying, positionMs, durationMs)
                return
            }
            val intent = Intent(context, BackgroundPlaybackService::class.java).apply {
                putExtra(EXTRA_MODE, MODE_PLAYBACK)
                putExtra(EXTRA_TITLE, title)
                putExtra(EXTRA_PLAYING, isPlaying)
                putExtra(EXTRA_POSITION_MS, positionMs)
                putExtra(EXTRA_DURATION_MS, durationMs)
            }
            ContextCompat.startForegroundService(context, intent)
        }
    }

    private val activeModes = mutableSetOf<String>()
    private var title = "نشاط يعمل في الخلفية"
    private var isPlaying = false
    private var positionMs = 0L
    private var durationMs = 0L
    private var wakeLock: PowerManager.WakeLock? = null
    private lateinit var mediaSession: MediaSessionCompat

    override fun onCreate() {
        super.onCreate()
        runningService = this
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
        mediaSession = MediaSessionCompat(this, "KM2VideoPlayback").apply {
            setCallback(object : MediaSessionCompat.Callback() {
                override fun onPlay() = dispatchPlaybackAction("play")
                override fun onPause() = dispatchPlaybackAction("pause")
                override fun onSkipToPrevious() = dispatchPlaybackAction("previous")
                override fun onSkipToNext() = dispatchPlaybackAction("next")
                override fun onSeekTo(pos: Long) = dispatchPlaybackAction("seekTo", pos)
            })
            setFlags(
                MediaSessionCompat.FLAG_HANDLES_MEDIA_BUTTONS or
                    MediaSessionCompat.FLAG_HANDLES_TRANSPORT_CONTROLS
            )
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null) {
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
            return START_NOT_STICKY
        }
        when (intent.action) {
            ACTION_PLAY -> {
                dispatchPlaybackAction("play")
                return START_NOT_STICKY
            }
            ACTION_PAUSE -> {
                dispatchPlaybackAction("pause")
                return START_NOT_STICKY
            }
            ACTION_PREVIOUS -> {
                dispatchPlaybackAction("previous")
                return START_NOT_STICKY
            }
            ACTION_NEXT -> {
                dispatchPlaybackAction("next")
                return START_NOT_STICKY
            }
        }

        val mode = intent?.getStringExtra(EXTRA_MODE) ?: MODE_PLAYBACK
        if (intent?.action == ACTION_STOP_MODE) {
            activeModes.remove(mode)
        } else {
            activeModes.add(mode)
            title = intent?.getStringExtra(EXTRA_TITLE) ?: title
            if (mode == MODE_PLAYBACK) {
                if (intent.hasExtra(EXTRA_PLAYING)) {
                    isPlaying = intent.getBooleanExtra(EXTRA_PLAYING, false)
                } else {
                    isPlaying = true
                }
                positionMs = intent.getLongExtra(EXTRA_POSITION_MS, positionMs)
                durationMs = intent.getLongExtra(EXTRA_DURATION_MS, durationMs)
            }
        }

        if (activeModes.isEmpty()) {
            mediaSession.isActive = false
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelfResult(startId)
            return START_NOT_STICKY
        }

        updateWakeLock()
        updateMediaSession()
        showForegroundNotification()
        return START_STICKY
    }

    private fun applyPlaybackUpdate(
        title: String,
        isPlaying: Boolean,
        positionMs: Long,
        durationMs: Long
    ) {
        activeModes.add(MODE_PLAYBACK)
        this.title = title
        this.isPlaying = isPlaying
        this.positionMs = positionMs
        this.durationMs = durationMs
        updateWakeLock()
        updateMediaSession()
        showForegroundNotification()
    }

    private fun showForegroundNotification() {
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
    }

    private fun updateWakeLock() {
        if (MODE_DOWNLOAD in activeModes || (MODE_PLAYBACK in activeModes && isPlaying)) {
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

    private fun updateMediaSession() {
        if (MODE_PLAYBACK !in activeModes) {
            mediaSession.isActive = false
            return
        }
        mediaSession.setMetadata(
            MediaMetadataCompat.Builder()
                .putString(MediaMetadataCompat.METADATA_KEY_TITLE, title)
                .putLong(MediaMetadataCompat.METADATA_KEY_DURATION, durationMs)
                .build()
        )
        val actions = PlaybackStateCompat.ACTION_PLAY or
            PlaybackStateCompat.ACTION_PAUSE or
            PlaybackStateCompat.ACTION_PLAY_PAUSE or
            PlaybackStateCompat.ACTION_SKIP_TO_PREVIOUS or
            PlaybackStateCompat.ACTION_SKIP_TO_NEXT or
            PlaybackStateCompat.ACTION_SEEK_TO
        mediaSession.setPlaybackState(
            PlaybackStateCompat.Builder()
                .setActions(actions)
                .setState(
                    if (isPlaying) PlaybackStateCompat.STATE_PLAYING else PlaybackStateCompat.STATE_PAUSED,
                    positionMs,
                    if (isPlaying) 1f else 0f
                )
                .build()
        )
        mediaSession.isActive = true
    }

    private fun dispatchPlaybackAction(action: String, position: Long? = null) {
        PlaybackControlBridge.dispatch(action, position)
    }

    private fun actionPendingIntent(action: String, requestCode: Int): android.app.PendingIntent {
        val intent = Intent(this, BackgroundPlaybackService::class.java).apply {
            this.action = action
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) PendingIntent.FLAG_IMMUTABLE else 0)
        return PendingIntent.getService(this, requestCode, intent, flags)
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
        val builder = NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(android.R.drawable.ic_media_play)
            .setContentIntent(pendingIntent)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
        if (MODE_PLAYBACK in activeModes) {
            builder
                .addAction(
                    NotificationCompat.Action(
                        android.R.drawable.ic_media_previous,
                        "السابق",
                        actionPendingIntent(ACTION_PREVIOUS, 1)
                    )
                )
                .addAction(
                    NotificationCompat.Action(
                        if (isPlaying) android.R.drawable.ic_media_pause else android.R.drawable.ic_media_play,
                        if (isPlaying) "إيقاف مؤقت" else "تشغيل",
                        actionPendingIntent(if (isPlaying) ACTION_PAUSE else ACTION_PLAY, 2)
                    )
                )
                .addAction(
                    NotificationCompat.Action(
                        android.R.drawable.ic_media_next,
                        "التالي",
                        actionPendingIntent(ACTION_NEXT, 3)
                    )
                )
                .setStyle(
                    MediaStyle()
                        .setMediaSession(mediaSession.sessionToken)
                        .setShowActionsInCompactView(0, 1, 2)
                )
        }
        return builder.build()
    }

    override fun onDestroy() {
        releaseWakeLock()
        mediaSession.isActive = false
        mediaSession.release()
        stopForeground(STOP_FOREGROUND_REMOVE)
        if (runningService === this) runningService = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
