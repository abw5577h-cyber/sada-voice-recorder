package com.sada.sada_recorder

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import org.json.JSONArray
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

/**
 * Dual-mode Android Foreground Service for uninterrupted recordings up to 3 hours:
 *
 * 1) Standard mode (`liveTranscribe = false`):
 *    MPEG-4 / AAC-LC mono 16 kHz @ 48 kbps (~64.8 MB for 3 hours).
 *
 * 2) Interview / Speech-to-Text mode (`liveTranscribe = true`):
 *    Lossless 16 kHz mono PCM16 AudioRecord writing a valid RIFF/WAV file directly
 *    AND streaming voiced 1.2s–4.5s speech chunks live into WhisperBridge so Arabic
 *    text appears on screen WHILE speaking, with pause-based speaker alternation in
 *    Interview mode!
 */
class RecordingService : Service() {

    companion object {
        const val CHANNEL_ID = "sada_recording_channel"
        const val NOTIFICATION_ID = 4102
        const val MAX_DURATION_MS = 10_800_000 // 3 hours exact
        const val PCM_SAMPLE_RATE = 16_000

        const val ACTION_START = "com.sada.sada_recorder.ACTION_START"
        const val ACTION_PAUSE = "com.sada.sada_recorder.ACTION_PAUSE"
        const val ACTION_RESUME = "com.sada.sada_recorder.ACTION_RESUME"
        const val ACTION_STOP = "com.sada.sada_recorder.ACTION_STOP"

        const val EXTRA_FILE_PATH = "file_path"
        const val EXTRA_SAMPLE_RATE = "sample_rate"
        const val EXTRA_BIT_RATE = "bit_rate"
        const val EXTRA_LIVE_TRANSCRIBE = "live_transcribe"
        const val EXTRA_INTERVIEW_MODE = "interview_mode"
        const val EXTRA_LANGUAGE = "language"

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
        var elapsedMs: Long = 0L
            private set

        private val liveSegmentsLock = Any()
        private var liveSegments = JSONArray()

        var onAmplitudeUpdate: ((Double, Long) -> Unit)? = null
        var onLiveTranscript: ((String) -> Unit)? = null
        var onMaxDurationReached: ((String?) -> Unit)? = null

        @Volatile
        private var activeInstance: RecordingService? = null

        fun stopNow(): Map<String, Any?> {
            val inst = activeInstance
            val savedPath = inst?.stopInternal() ?: currentFilePath
            val dur = elapsedMs
            val segmentsCopy = synchronized(liveSegmentsLock) { liveSegments.toString() }
            inst?.stopSelf()
            val sizeBytes = if (savedPath != null) File(savedPath).length() else 0L
            return mapOf(
                "filePath" to savedPath,
                "durationMs" to dur,
                "sizeBytes" to sizeBytes,
                "liveSegmentsJson" to segmentsCopy
            )
        }
    }

    private var recorder: MediaRecorder? = null
    private var audioRecord: AudioRecord? = null
    private var pcmThread: Thread? = null
    @Volatile
    private var pcmStopFlag = false
    private var usingPcmLiveMode = false
    private var liveLanguage = "ar"
    private var isInterviewMode = false

    private var wakeLock: PowerManager.WakeLock? = null
    private val handler = Handler(Looper.getMainLooper())
    private var startRealtimeMs: Long = 0L
    private var accumulatedMs: Long = 0L

    private val meterRunnable = object : Runnable {
        override fun run() {
            if (!isRecording || usingPcmLiveMode) return
            try {
                if (!isPaused) {
                    val rawAmp = recorder?.maxAmplitude ?: 0
                    val normalized = min(1.0, rawAmp / 24000.0)
                    elapsedMs = accumulatedMs + (SystemClock.elapsedRealtime() - startRealtimeMs)
                    if (elapsedMs >= MAX_DURATION_MS) {
                        val saved = stopInternal()
                        onMaxDurationReached?.invoke(saved)
                        return
                    }
                    onAmplitudeUpdate?.invoke(normalized, elapsedMs)
                }
            } catch (_: Exception) {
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
                val sampleRate = intent.getIntExtra(EXTRA_SAMPLE_RATE, PCM_SAMPLE_RATE)
                val bitRate = intent.getIntExtra(EXTRA_BIT_RATE, 48_000)
                val live = intent.getBooleanExtra(EXTRA_LIVE_TRANSCRIBE, false)
                val interview = intent.getBooleanExtra(EXTRA_INTERVIEW_MODE, false)
                val lang = intent.getStringExtra(EXTRA_LANGUAGE) ?: "ar"
                startInternal(path, sampleRate, bitRate, live, interview, lang)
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

    private fun startInternal(
        filePath: String,
        sampleRate: Int,
        bitRate: Int,
        liveTranscribe: Boolean,
        interviewMode: Boolean,
        language: String
    ) {
        if (isRecording) stopInternal()

        File(filePath).parentFile?.mkdirs()
        synchronized(liveSegmentsLock) { liveSegments = JSONArray() }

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
        currentFilePath = filePath
        usingPcmLiveMode = liveTranscribe
        isInterviewMode = interviewMode
        liveLanguage = language
        accumulatedMs = 0L
        elapsedMs = 0L
        isPaused = false
        isRecording = true
        startRealtimeMs = SystemClock.elapsedRealtime()

        if (liveTranscribe) {
            startPcmLiveCapture(filePath)
        } else {
            startAacMediaRecorder(filePath, sampleRate, bitRate)
        }

        handler.removeCallbacks(notificationTickRunnable)
        handler.postDelayed(notificationTickRunnable, 1000L)
    }

    private fun startAacMediaRecorder(filePath: String, sampleRate: Int, bitRate: Int) {
        val mr = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(this)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }

        mr.apply {
            try {
                setAudioSource(MediaRecorder.AudioSource.VOICE_RECOGNITION)
            } catch (_: Exception) {
                setAudioSource(MediaRecorder.AudioSource.MIC)
            }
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
        handler.removeCallbacks(meterRunnable)
        handler.post(meterRunnable)
    }

    @SuppressLint("MissingPermission")
    private fun startPcmLiveCapture(wavPath: String) {
        val minBuf = AudioRecord.getMinBufferSize(
            PCM_SAMPLE_RATE,
            AudioFormat.CHANNEL_IN_MONO,
            AudioFormat.ENCODING_PCM_16BIT
        )
        val bufferSize = max(minBuf, PCM_SAMPLE_RATE * 2) // >= 1s buffer

        var ar = try {
            AudioRecord(
                MediaRecorder.AudioSource.VOICE_RECOGNITION,
                PCM_SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize
            )
        } catch (_: Exception) {
            null
        }
        if (ar == null || ar.state != AudioRecord.STATE_INITIALIZED) {
            try { ar?.release() } catch (_: Exception) {}
            ar = AudioRecord(
                MediaRecorder.AudioSource.MIC,
                PCM_SAMPLE_RATE,
                AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT,
                bufferSize
            )
        }

        audioRecord = ar
        pcmStopFlag = false
        ar.startRecording()

        pcmThread = Thread {
            val raf = RandomAccessFile(wavPath, "rw")
            raf.setLength(0)
            writeWavHeaderPlaceholder(raf)

            val readShorts = ShortArray(1600) // 100 ms per read @ 16 kHz
            val readBytes = ByteArray(readShorts.size * 2)
            val byteBuf = ByteBuffer.wrap(readBytes).order(ByteOrder.LITTLE_ENDIAN)

            // Live utterance buffer (max 4.5s, flushes after 0.65s pause once >= 1.1s spoken)
            val maxChunkSamples = (PCM_SAMPLE_RATE * 4.5).toInt()
            val minChunkSamples = (PCM_SAMPLE_RATE * 1.1).toInt()
            val liveBuf = FloatArray(maxChunkSamples)
            var liveLen = 0
            var liveStartMs = 0L
            var silenceFrames = 0
            var voicedFrames = 0
            var totalSamplesWritten = 0L
            var lastSpeechEndMs = 0L
            var currentSpeakerId = 1
            var lastMeterMs = 0L

            try {
                while (!pcmStopFlag) {
                    if (isPaused) {
                        Thread.sleep(50L)
                        continue
                    }

                    val n = ar.read(readShorts, 0, readShorts.size)
                    if (n <= 0) continue

                    // Write lossless PCM16 directly to WAV file
                    byteBuf.clear()
                    var sumSq = 0.0
                    for (i in 0 until n) {
                        val s = readShorts[i]
                        byteBuf.putShort(s)
                        val f = s / 32768.0
                        sumSq += f * f
                    }
                    raf.write(readBytes, 0, n * 2)
                    totalSamplesWritten += n
                    val nowMs = (totalSamplesWritten * 1000L) / PCM_SAMPLE_RATE
                    elapsedMs = nowMs

                    val rms = sqrt(sumSq / n)
                    val normAmp = min(1.0, rms * 4.8)

                    if (nowMs - lastMeterMs >= 65L) {
                        lastMeterMs = nowMs
                        handler.post {
                            if (isRecording && !isPaused) {
                                onAmplitudeUpdate?.invoke(normAmp, nowMs)
                            }
                        }
                    }

                    // Append to rolling live buffer
                    if (liveLen == 0) {
                        liveStartMs = max(0L, nowMs - (n * 1000L) / PCM_SAMPLE_RATE)
                    }
                    val isSpeechFrame = rms >= 0.008
                    if (isSpeechFrame) {
                        silenceFrames = 0
                        voicedFrames++
                        if (isInterviewMode && lastSpeechEndMs > 0L && (nowMs - lastSpeechEndMs) >= 1300L && liveLen == 0) {
                            currentSpeakerId = if (currentSpeakerId == 1) 2 else 1
                        }
                    } else {
                        silenceFrames++
                    }

                    val space = maxChunkSamples - liveLen
                    val toCopy = min(n, space)
                    for (i in 0 until toCopy) {
                        liveBuf[liveLen + i] = readShorts[i] / 32768.0f
                    }
                    liveLen += toCopy

                    val pausedAfterSpeech = voicedFrames >= 3 && silenceFrames >= 7 && liveLen >= minChunkSamples
                    val bufferFull = liveLen >= maxChunkSamples
                    if (pausedAfterSpeech || bufferFull) {
                        if (voicedFrames >= 3) {
                            val slice = liveBuf.copyOf(liveLen)
                            val chunkOffset = liveStartMs
                            val spId = currentSpeakerId
                            lastSpeechEndMs = nowMs
                            WhisperBridge.submitLiveChunk(
                                pcm = slice,
                                offsetMs = chunkOffset,
                                language = liveLanguage,
                                speakerId = spId
                            ) { newSegs ->
                                val serialized = synchronized(liveSegmentsLock) {
                                    for (obj in newSegs) liveSegments.put(obj)
                                    liveSegments.toString()
                                }
                                handler.post { onLiveTranscript?.invoke(serialized) }
                            }
                        }
                        liveLen = 0
                        voicedFrames = 0
                        silenceFrames = 0
                    }

                    if (elapsedMs >= MAX_DURATION_MS) {
                        handler.post {
                            val saved = stopInternal()
                            onMaxDurationReached?.invoke(saved)
                        }
                        break
                    }
                }

                // Flush trailing spoken audio when user presses Stop
                if (voicedFrames >= 2 && liveLen >= 4800) {
                    val tail = liveBuf.copyOf(liveLen)
                    val spId = currentSpeakerId
                    WhisperBridge.submitLiveChunk(
                        pcm = tail,
                        offsetMs = liveStartMs,
                        language = liveLanguage,
                        speakerId = spId
                    ) { newSegs ->
                        val serialized = synchronized(liveSegmentsLock) {
                            for (obj in newSegs) liveSegments.put(obj)
                            liveSegments.toString()
                        }
                        handler.post { onLiveTranscript?.invoke(serialized) }
                    }
                }
            } catch (_: Exception) {
            } finally {
                val dataBytes = totalSamplesWritten * 2L
                try {
                    patchWavHeader(raf, dataBytes, PCM_SAMPLE_RATE, 1, 16)
                    raf.close()
                } catch (_: Exception) {
                }
            }
        }
        pcmThread?.start()
    }

    private fun writeWavHeaderPlaceholder(raf: RandomAccessFile) {
        raf.write(ByteArray(44))
    }

    private fun patchWavHeader(
        raf: RandomAccessFile,
        dataSize: Long,
        sampleRate: Int,
        channels: Int,
        bitsPerSample: Int
    ) {
        val byteRate = sampleRate * channels * (bitsPerSample / 8)
        val blockAlign = channels * (bitsPerSample / 8)
        val header = ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN)
        header.put("RIFF".toByteArray(Charsets.US_ASCII))
        header.putInt((36L + dataSize).toInt())
        header.put("WAVE".toByteArray(Charsets.US_ASCII))
        header.put("fmt ".toByteArray(Charsets.US_ASCII))
        header.putInt(16) // PCM chunk size
        header.putShort(1.toShort()) // AudioFormat PCM
        header.putShort(channels.toShort())
        header.putInt(sampleRate)
        header.putInt(byteRate)
        header.putShort(blockAlign.toShort())
        header.putShort(bitsPerSample.toShort())
        header.put("data".toByteArray(Charsets.US_ASCII))
        header.putInt(dataSize.toInt())
        raf.seek(0)
        raf.write(header.array())
    }

    private fun pauseInternal() {
        if (!isRecording || isPaused) return
        try {
            if (!usingPcmLiveMode) {
                recorder?.pause()
                accumulatedMs += SystemClock.elapsedRealtime() - startRealtimeMs
                elapsedMs = accumulatedMs
            }
            isPaused = true
            updateNotification(paused = true)
        } catch (_: Exception) {
        }
    }

    private fun resumeInternal() {
        if (!isRecording || !isPaused) return
        try {
            if (!usingPcmLiveMode) {
                recorder?.resume()
                startRealtimeMs = SystemClock.elapsedRealtime()
            }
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
            if (usingPcmLiveMode) {
                pcmStopFlag = true
                try { audioRecord?.stop() } catch (_: Exception) {}
                try { pcmThread?.join(1500L) } catch (_: Exception) {}
                try { audioRecord?.release() } catch (_: Exception) {}
                audioRecord = null
                pcmThread = null
            } else if (isRecording) {
                if (!isPaused) {
                    accumulatedMs += SystemClock.elapsedRealtime() - startRealtimeMs
                }
                elapsedMs = accumulatedMs
                try { recorder?.stop() } catch (_: Exception) {}
                try { recorder?.reset() } catch (_: Exception) {}
                try { recorder?.release() } catch (_: Exception) {}
                recorder = null
            }
        } finally {
            isRecording = false
            isPaused = false
            usingPcmLiveMode = false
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
            wakeLock?.acquire(MAX_DURATION_MS + 600_000L)
        }
    }

    private fun releaseWakeLock() {
        try {
            if (wakeLock?.isHeld == true) wakeLock?.release()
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
            this, 0, launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }

        val status = if (paused) "متوقف مؤقتاً" else if (usingPcmLiveMode) "نسخ حي عربي" else "جارٍ التسجيل محلياً"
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
