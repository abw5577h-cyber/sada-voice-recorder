package com.sada.sada_recorder

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.MediaMetadataRetriever
import android.media.MediaPlayer
import android.media.PlaybackParams
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {

    private val AUDIO_CHANNEL = "com.sada.recorder/audio"
    private val AMP_CHANNEL = "com.sada.recorder/amplitude"
    private val REQ_RECORD_AUDIO = 2001
    private val REQ_PICK_AUDIO = 2002
    private val REQ_PICK_MODEL = 2003

    private var mediaPlayer: MediaPlayer? = null
    private var currentPlaybackSpeed: Float = 1.0f
    private var pendingPermissionResult: MethodChannel.Result? = null
    private var pendingPickResult: MethodChannel.Result? = null
    private var ampEventSink: EventChannel.EventSink? = null
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, AMP_CHANNEL)
            .setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    ampEventSink = events
                    RecordingService.onAmplitudeUpdate = { amp, elapsedMs ->
                        mainHandler.post {
                            ampEventSink?.success(
                                mapOf(
                                    "amplitude" to amp,
                                    "elapsedMs" to elapsedMs,
                                    "isPaused" to RecordingService.isPaused
                                )
                            )
                        }
                    }
                    RecordingService.onLiveTranscript = { segmentsJson ->
                        mainHandler.post {
                            ampEventSink?.success(
                                mapOf(
                                    "event" to "live_transcript",
                                    "segmentsJson" to segmentsJson
                                )
                            )
                        }
                    }
                    RecordingService.onMaxDurationReached = { path ->
                        mainHandler.post {
                            ampEventSink?.success(
                                mapOf(
                                    "event" to "max_duration_reached",
                                    "filePath" to path
                                )
                            )
                        }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    ampEventSink = null
                    RecordingService.onAmplitudeUpdate = null
                    RecordingService.onLiveTranscript = null
                }
            })

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AUDIO_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getStorageDir" -> {
                        val dir = File(filesDir, "sada_recordings")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    "requestPermissions" -> handlePermissionRequest(result)
                    "hasRecordPermission" -> {
                        val granted = ContextCompat.checkSelfPermission(
                            this,
                            Manifest.permission.RECORD_AUDIO
                        ) == PackageManager.PERMISSION_GRANTED
                        result.success(granted)
                    }
                    "startRecording" -> {
                        val path = call.argument<String>("filePath")
                        val sampleRate = call.argument<Int>("sampleRate") ?: 16_000
                        val bitRate = call.argument<Int>("bitRate") ?: 48_000
                        val liveTranscribe = call.argument<Boolean>("liveTranscribe") ?: false
                        val interviewMode = call.argument<Boolean>("interviewMode") ?: false
                        val language = call.argument<String>("language") ?: "ar"
                        if (path.isNullOrBlank()) {
                            result.error("INVALID_PATH", "Recording path is empty", null)
                            return@setMethodCallHandler
                        }
                        if (ContextCompat.checkSelfPermission(
                                this,
                                Manifest.permission.RECORD_AUDIO
                            ) != PackageManager.PERMISSION_GRANTED
                        ) {
                            result.error("PERMISSION_DENIED", "RECORD_AUDIO permission missing", null)
                            return@setMethodCallHandler
                        }
                        val intent = Intent(this, RecordingService::class.java).apply {
                            action = RecordingService.ACTION_START
                            putExtra(RecordingService.EXTRA_FILE_PATH, path)
                            putExtra(RecordingService.EXTRA_SAMPLE_RATE, sampleRate)
                            putExtra(RecordingService.EXTRA_BIT_RATE, bitRate)
                            putExtra(RecordingService.EXTRA_LIVE_TRANSCRIBE, liveTranscribe)
                            putExtra(RecordingService.EXTRA_INTERVIEW_MODE, interviewMode)
                            putExtra(RecordingService.EXTRA_LANGUAGE, language)
                        }
                        ContextCompat.startForegroundService(this, intent)
                        result.success(true)
                    }
                    "pauseRecording" -> {
                        startService(Intent(this, RecordingService::class.java).apply {
                            action = RecordingService.ACTION_PAUSE
                        })
                        result.success(true)
                    }
                    "resumeRecording" -> {
                        startService(Intent(this, RecordingService::class.java).apply {
                            action = RecordingService.ACTION_RESUME
                        })
                        result.success(true)
                    }
                    "stopRecording" -> {
                        result.success(RecordingService.stopNow())
                    }
                    "play" -> {
                        val path = call.argument<String>("filePath")
                        val positionMs = call.argument<Int>("positionMs") ?: 0
                        val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
                        playAudio(path, positionMs, speed, result)
                    }
                    "pausePlayback" -> {
                        try {
                            mediaPlayer?.pause()
                            result.success(mediaPlayer?.currentPosition ?: 0)
                        } catch (e: Exception) {
                            result.error("PLAYBACK_ERROR", e.message, null)
                        }
                    }
                    "seekTo" -> {
                        val ms = call.argument<Int>("positionMs") ?: 0
                        try {
                            mediaPlayer?.seekTo(ms)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("SEEK_ERROR", e.message, null)
                        }
                    }
                    "setSpeed" -> {
                        val speed = (call.argument<Double>("speed") ?: 1.0).toFloat()
                        currentPlaybackSpeed = speed.coerceIn(0.5f, 3.0f)
                        applyPlaybackSpeed()
                        result.success(true)
                    }
                    "getPlaybackPosition" -> {
                        val mp = mediaPlayer
                        result.success(
                            mapOf(
                                "positionMs" to (mp?.currentPosition ?: 0),
                                "durationMs" to (mp?.duration ?: 0),
                                "isPlaying" to (mp?.isPlaying ?: false)
                            )
                        )
                    }
                    "pickAudioFile" -> {
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "audio/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_AUDIO)
                    }
                    "pickModelFile" -> {
                        pendingPickResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_PICK_MODEL)
                    }
                    "getWhisperStatus" -> result.success(WhisperBridge.getStatusMap())
                    "ensureBundledModel" -> {
                        Thread {
                            try {
                                val modelDir = File(filesDir, "sada_models")
                                if (!modelDir.exists()) modelDir.mkdirs()
                                val dest = File(modelDir, "ggml-small-q5_1.bin")
                                if (!dest.exists() || dest.length() < 150_000_000L) {
                                    val tmp = File(modelDir, "ggml-small-q5_1.bin.tmp")
                                    assets.open("models/ggml-small-q5_1.bin").use { input ->
                                        FileOutputStream(tmp).use { output ->
                                            input.copyTo(output, 1024 * 128)
                                        }
                                    }
                                    if (dest.exists()) dest.delete()
                                    tmp.renameTo(dest)
                                }
                                val ok = WhisperBridge.loadModel(dest.absolutePath, false)
                                mainHandler.post {
                                    result.success(if (ok) dest.absolutePath else null)
                                }
                            } catch (_: Exception) {
                                mainHandler.post { result.success(null) }
                            }
                        }.start()
                    }
                    "deleteAudioFile" -> {
                        val path = call.argument<String>("filePath")
                        val deleted = try {
                            if (!path.isNullOrBlank()) {
                                val f = File(path)
                                if (f.exists()) f.delete() else true
                            } else true
                        } catch (_: Exception) {
                            false
                        }
                        result.success(deleted)
                    }
                    "loadWhisperModel" -> {
                        val path = call.argument<String>("modelPath")
                        val useGpu = call.argument<Boolean>("useGpu") ?: true
                        if (path.isNullOrBlank()) {
                            result.success(false)
                        } else {
                            result.success(WhisperBridge.loadModel(path, useGpu))
                        }
                    }
                    "cancelTranscription" -> {
                        WhisperBridge.cancelTranscription()
                        result.success(true)
                    }
                    "transcribeFileNative" -> {
                        val path = call.argument<String>("audioPath") ?: ""
                        val lang = call.argument<String>("language") ?: "ar"
                        WhisperBridge.transcribeFileAsync(
                            audioPath = path,
                            language = lang,
                            onProgress = { payload ->
                                ampEventSink?.success(payload + mapOf("event" to "whisper_progress"))
                            },
                            onError = { msg ->
                                ampEventSink?.success(mapOf("event" to "whisper_error", "message" to msg))
                            }
                        )
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun handlePermissionRequest(result: MethodChannel.Result) {
        val needed = mutableListOf<String>()
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO)
            != PackageManager.PERMISSION_GRANTED
        ) {
            needed.add(Manifest.permission.RECORD_AUDIO)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(this, Manifest.permission.POST_NOTIFICATIONS)
            != PackageManager.PERMISSION_GRANTED
        ) {
            needed.add(Manifest.permission.POST_NOTIFICATIONS)
        }
        if (needed.isEmpty()) {
            result.success(true)
            return
        }
        pendingPermissionResult = result
        ActivityCompat.requestPermissions(this, needed.toTypedArray(), REQ_RECORD_AUDIO)
    }

    private fun playAudio(
        path: String?,
        positionMs: Int,
        speed: Float,
        result: MethodChannel.Result
    ) {
        if (path.isNullOrBlank() || !File(path).exists()) {
            result.error("FILE_NOT_FOUND", "Audio file does not exist locally", null)
            return
        }
        try {
            currentPlaybackSpeed = speed.coerceIn(0.5f, 3.0f)
            mediaPlayer?.release()
            mediaPlayer = MediaPlayer().apply {
                setDataSource(path)
                prepare()
                if (positionMs > 0) seekTo(positionMs)
                applyPlaybackSpeedOn(this, currentPlaybackSpeed)
                start()
            }
            result.success(mediaPlayer?.duration ?: 0)
        } catch (e: Exception) {
            result.error("PLAY_ERROR", e.message, null)
        }
    }

    private fun applyPlaybackSpeed() {
        mediaPlayer?.let { applyPlaybackSpeedOn(it, currentPlaybackSpeed) }
    }

    private fun applyPlaybackSpeedOn(player: MediaPlayer, speed: Float) {
        try {
            val params: PlaybackParams = player.playbackParams
            params.speed = speed
            player.playbackParams = params
        } catch (_: Exception) {
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_RECORD_AUDIO) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.RECORD_AUDIO
            ) == PackageManager.PERMISSION_GRANTED
            pendingPermissionResult?.success(granted)
            pendingPermissionResult = null
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_PICK_AUDIO) {
            val uri: Uri? = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                pendingPickResult?.success(null)
                pendingPickResult = null
                return
            }
            try {
                val displayName = queryDisplayName(uri) ?: "imported_${System.currentTimeMillis()}.m4a"
                val destDir = File(filesDir, "sada_recordings")
                if (!destDir.exists()) destDir.mkdirs()
                val destFile = File(destDir, "${System.currentTimeMillis()}_$displayName")
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(destFile).use { output ->
                        input.copyTo(output)
                    }
                }
                val retriever = MediaMetadataRetriever()
                retriever.setDataSource(destFile.absolutePath)
                val durMs = retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)
                    ?.toLongOrNull() ?: 0L
                retriever.release()
                pendingPickResult?.success(
                    mapOf(
                        "filePath" to destFile.absolutePath,
                        "title" to displayName.substringBeforeLast('.'),
                        "durationMs" to durMs,
                        "sizeBytes" to destFile.length()
                    )
                )
            } catch (e: Exception) {
                pendingPickResult?.error("IMPORT_ERROR", e.message, null)
            } finally {
                pendingPickResult = null
            }
        } else if (requestCode == REQ_PICK_MODEL) {
            val uri: Uri? = data?.data
            if (resultCode != RESULT_OK || uri == null) {
                pendingPickResult?.success(null)
                pendingPickResult = null
                return
            }
            try {
                val displayName = queryDisplayName(uri) ?: "model_${System.currentTimeMillis()}.bin"
                val destDir = File(filesDir, "sada_models")
                if (!destDir.exists()) destDir.mkdirs()
                val destFile = File(destDir, displayName)
                contentResolver.openInputStream(uri)?.use { input ->
                    FileOutputStream(destFile).use { output ->
                        input.copyTo(output)
                    }
                }
                pendingPickResult?.success(
                    mapOf(
                        "filePath" to destFile.absolutePath,
                        "fileName" to displayName,
                        "sizeBytes" to destFile.length()
                    )
                )
            } catch (e: Exception) {
                pendingPickResult?.error("MODEL_IMPORT_ERROR", e.message, null)
            } finally {
                pendingPickResult = null
            }
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, null, null, null, null)?.use { cursor ->
            val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (idx >= 0 && cursor.moveToFirst()) return cursor.getString(idx)
        }
        return null
    }

    override fun onDestroy() {
        mediaPlayer?.release()
        mediaPlayer = null
        super.onDestroy()
    }
}
