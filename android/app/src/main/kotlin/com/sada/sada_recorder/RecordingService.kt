package com.sada.sada_recorder

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import java.io.File
import kotlin.math.min

/**
 * Robust Android Foreground Service designed for uninterrupted recordings
 * up to 3 hours (10,800 seconds) with low memory & battery footprint.
 *
 * Audio format: MPEG-4 / AAC-LC mono 16 kHz @ 48 kbps (~64.8 MB for 3 hours),
 * optimal for Whisper.cpp / Sherpa-ONNX offline speech-to-text accuracy & speed.
 */
class RecordingService : Service() {

    companion object {
        const val CHANNEL_ID = "sada_recording_channel"
        const val NOTIFICATION_ID = 4102
        const val MAX_DURATION_MS = 10_800_000 // 3 hours exact

        const val ACTION_START = "com.sada.sada_recorder.ACTION_START"
        const val ACTION_PAUSE = "com.sada.sada_recorder.ACTION_PAUSE"
        const val ACTION_RESUME = "com.sada.sada_recorder.ACTION_RESUME"
        const val ACTION_STOP = "com.sada.sada_recorder.ACTION_STOP"

        const val EXTRA_FILE_PATH = "file_path"
        const val EXTRA_SAMPLE_RATE = "sample_rate"
        const val EXTRA_BIT_RATE = "bit_rate"

        @Volatile
        var isRecording: Boolean = false
            private set

        @Volatile
        var isPaused: Boolean = false
            private set

        @Volatile
        var currentFilePath: String? = null
            private set

        @Volatile
        var currentAmplitude: Double = 0.0
            private set

        @Volatile
        var elapsedMs: Long = 0L
            private set

        var onAmplitudeUpdate: ((Double, Long) -> Unit)? = null
        var onMaxDurationReached: ((String?) -> Unit)? = null

        @Volatile
        private var activeInstance: RecordingService? = null

        /** Synchronously stops and flushes the MP4/M4A file header (moov atom). */
        fun stopNow(): Map<String, Any?> {
            val inst = activeInstance
            val savedPath = inst?.stopInternal() ?: currentFilePath
            val dur = elapsedMs
            inst?.stopSelf()
            val sizeBytes = if (savedPath != null) File(savedPath).length() else 0L
            return mapOf(
                "filePath" to savedPath,
                "durationMs" to dur,
                "sizeBytes" to sizeBytes
            )
        }
    }

    private var recorder: MediaRecorder? = null
    private var wakeLock: PowerManager.WakeLock? = null
    private val handler = Handler(Looper.getMainLooper())

    private var startRealtimeMs: Long = 0L
    private var accumulatedMs: Long = 0L

    private val meterRunnable = object : Runnable {
        override fun run() {
            if (!isRecording) return
            try {
                if (!isPaused) {
                    val rawAmp = recorder?.maxAmplitude ?: 0
                    val normalized = min(1.0, rawAmp / 32767.0)
                    currentAmplitude = normalized
                    elapsedMs = accumulatedMs + (SystemClock.elapsedRealtime() - startRealtimeMs)
                    if (elapsedMs >= MAX_DURATION_MS) {
                        val saved = stopInternal()
                        onMaxDurationReached?.invoke(saved)
                        return
                    }
                    onAmplitudeUpdate?.invoke(normalized, elapsedMs)
                } else {
                    currentAmplitude = 0.0
                }
            } catch (_: Exception) {
                currentAmplitude = 0.0
            }
            handler.postDelayed(this, 60L)
        }
    }

    private val notificationTickRunnable = object : Runnable {
        override fun run() {
            if (!isRecording) return
            updateNotification(isPaused)
            handler.postDelayed(this, 1000L)
        }
    }

    override fun onCreate() {
        super.onCreate()
        activeInstance = this
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_START -> {
                val path = intent.getStringExtra(EXTRA_FILE_PATH) ?: return START_NOT_STICKY
                val sampleRate = intent.getIntExtra(EXTRA_SAMPLE_RATE, 16_000)
                val bitRate = intent.getIntExtra(EXTRA_BIT_RATE, 48_000)
                startInternal(path, sampleRate, bitRate)
            }
            ACTION_PAUSE -> pauseInternal()
            ACTION_RESUME -> resumeInternal()
            ACTION_STOP -> {
                stopInternal()
                stopSelf()
            }
        }
        return START_STICKY
    }

    private fun startInternal(filePath: String, sampleRate: Int, bitRate: Int) {
        if (isRecording) stopInternal()

        val outputFile = File(filePath)
        outputFile.parentFile?.mkdirs()

        val notification = buildNotification(paused = false, elapsedText = "00:00:00")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        acquireWakeLock()

        val mr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(this)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }

        mr.apply {
            setAudioSource(MediaRecorder.AudioSource.MIC)
            setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            setAudioChannels(1)
            setAudioSamplingRate(sampleRate)
            setAudioEncodingBitRate(bitRate)
            setMaxDuration(MAX_DURATION_MS)
            setOutputFile(filePath)
            setOnInfoListener { _, what, _ ->
                if (what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) {
                    val saved = stopInternal()
                    onMaxDurationReached?.invoke(saved)
                    stopSelf()
                }
            }
            prepare()
            start()
        }

        recorder = mr
        currentFilePath = filePath
        isRecording = true
        isPaused = false
        accumulatedMs = 0L
        elapsedMs = 0L
        startRealtimeMs = SystemClock.elapsedRealtime()

        handler.removeCallbacks(meterRunnable)
        handler.removeCallbacks(notificationTickRunnable)
        handler.post(meterRunnable)
        handler.postDelayed(notificationTickRunnable, 1000L)
    }

    private fun pauseInternal() {
        if (!isRecording || isPaused) return
        try {
            recorder?.pause()
            accumulatedMs += SystemClock.elapsedRealtime() - startRealtimeMs
            elapsedMs = accumulatedMs
            isPaused = true
            updateNotification(paused = true)
        } catch (_: Exception) {
        }
    }

    private fun resumeInternal() {
        if (!isRecording || !isPaused) return
        try {
            recorder?.resume()
            startRealtimeMs = SystemClock.elapsedRealtime()
            isPaused = false
            updateNotification(paused = false)
        } catch (_: Exception) {
        }
    }

    private fun stopInternal(): String? {
        handler.removeCallbacks(meterRunnable)
        handler.removeCallbacks(notificationTickRunnable)

        val savedPath = currentFilePath
        try {
            if (isRecording) {
                if (!isPaused) {
                    accumulatedMs += SystemClock.elapsedRealtime() - startRealtimeMs
                }
                elapsedMs = accumulatedMs
                recorder?.stop()
            }
        } catch (_: Exception) {
            // Recording stopped too quickly or interrupted
        } finally {
            try {
                recorder?.reset()
                recorder?.release()
            } catch (_: Exception) {
            }
            recorder = null
            isRecording = false
            isPaused = false
            currentAmplitude = 0.0
            releaseWakeLock()
            stopForeground(STOP_FOREGROUND_REMOVE)
        }
        return savedPath
    }

    private fun acquireWakeLock() {
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        if (wakeLock == null) {
            wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "sada:RecordingWakeLock")
        }
        if (wakeLock?.isHeld != true) {
            // 3 hours + 10 min safety buffer
            wakeLock?.acquire(MAX_DURATION_MS + 600_000L)
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) {
                wakeLock?.release()
            }
        } catch (_: Exception) {
        }
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                CHANNEL_ID,
                "تسجيل الصوت في الخلفية",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "إشعار مستمر أثناء التسجيل الصوتي حتى 3 ساعات"
                setShowBadge(false)
            }
            val nm = getSystemService(NotificationManager::class.java)
            nm.createNotificationChannel(channel)
        }
    }

    private fun updateNotification(paused: Boolean) {
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIFICATION_ID, buildNotification(paused, formatDuration(elapsedMs)))
    }

    private fun buildNotification(paused: Boolean, elapsedText: String): Notification {
        val launchIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pi = PendingIntent.getActivity(
            this,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val status = if (paused) "متوقف مؤقتاً" else "جارٍ التسجيل محلياً"
        return builder
            .setContentTitle("صدى — $status")
            .setContentText("$elapsedText / 03:00:00 (بدون إنترنت)")
            .setSmallIcon(android.R.drawable.ic_btn_speak_now)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(pi)
            .build()
    }

    private fun formatDuration(ms: Long): String {
        val totalSec = (ms / 1000L).coerceAtLeast(0L)
        val h = totalSec / 3600L
        val m = (totalSec % 3600L) / 60L
        val s = totalSec % 60L
        return String.format("%02d:%02d:%02d", h, m, s)
    }

    override fun onDestroy() {
        if (isRecording) stopInternal()
        if (activeInstance === this) activeInstance = null
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null
}
