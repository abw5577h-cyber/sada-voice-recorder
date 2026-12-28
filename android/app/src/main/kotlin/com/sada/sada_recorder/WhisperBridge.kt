package com.sada.sada_recorder

import android.os.Handler
import android.os.Looper
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlin.math.max
import kotlin.math.min

/**
 * Safe Kotlin wrapper around libsada_whisper.so (C++ VadProcessor + whisper.cpp JNI).
 * Handles loading quantized ggml-*.bin models, streaming 3-hour audio through
 * MediaCodec -> VAD silence stripping -> multi-threaded greedy decoding.
 */
object WhisperBridge {

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val cancelFlag = AtomicBoolean(false)

    @Volatile
    private var nativeLibAvailable = false

    @Volatile
    private var loadedModelPath: String? = null

    init {
        try {
            System.loadLibrary("sada_whisper")
            nativeLibAvailable = true
        } catch (_: UnsatisfiedLinkError) {
            nativeLibAvailable = false
        }
    }

    // Native JNI declarations matching whisper_jni.cpp
    private external fun nativeIsWhisperCompiled(): Boolean
    private external fun nativeLoadModel(modelPath: String, useGpu: Boolean): Boolean
    private external fun nativeFreeModel()
    private external fun nativeDetectSpeechChunks(
        pcmArray: FloatArray,
        maxChunkMs: Int,
        overlapMs: Int
    ): String

    private external fun nativeTranscribeChunk(
        pcmArray: FloatArray,
        chunkOffsetMs: Long,
        language: String,
        requestedThreads: Int
    ): String

    fun getStatusMap(): Map<String, Any?> {
        val whisperCompiled = if (nativeLibAvailable) {
            try {
                nativeIsWhisperCompiled()
            } catch (_: Exception) {
                false
            }
        } else false

        val hwCores = Runtime.getRuntime().availableProcessors()
        val recommendedThreads = max(2, min(6, if (hwCores > 2) hwCores - 2 else hwCores))
        return mapOf(
            "nativeLibAvailable" to nativeLibAvailable,
            "whisperCompiled" to whisperCompiled,
            "loadedModelPath" to loadedModelPath,
            "cpuCores" to hwCores,
            "recommendedThreads" to recommendedThreads
        )
    }

    fun loadModel(modelPath: String, useGpu: Boolean = true): Boolean {
        if (!nativeLibAvailable) return false
        val file = File(modelPath)
        if (!file.exists()) return false
        val ok = try {
            nativeLoadModel(modelPath, useGpu)
        } catch (_: Exception) {
            false
        }
        if (ok) loadedModelPath = modelPath
        return ok
    }

    fun freeModel() {
        if (!nativeLibAvailable) return
        try {
            nativeFreeModel()
        } catch (_: Exception) {
        }
        loadedModelPath = null
    }

    fun cancelTranscription() {
        cancelFlag.set(true)
    }

    /**
     * Streams a potentially 3-hour audio file window-by-window, trims silence
     * via C++ VAD, and runs multi-threaded whisper.cpp decoding, emitting live
     * progress & partial segments to Flutter on the main thread.
     */
    fun transcribeFileAsync(
        audioPath: String,
        language: String = "ar",
        onProgress: (Map<String, Any?>) -> Unit,
        onError: (String) -> Unit
    ) {
        cancelFlag.set(false)
        executor.execute {
            if (!nativeLibAvailable || !nativeIsWhisperCompiled()) {
                mainHandler.post {
                    onError("مكتبة whisper.cpp غير مدمجة في نسخة APK الحالية — شغّل scripts/setup_whisper_cpp.sh أو GitHub Actions للبناء الكامل.")
                }
                return@execute
            }
            if (loadedModelPath == null) {
                mainHandler.post {
                    onError("لم يتم تحميل ملف نموذج ggml-*.bin بعد. افتح تبويب النماذج لاستيراده.")
                }
                return@execute
            }

            try {
                val startWallMs = System.currentTimeMillis()
                var totalAudioMs = 0L
                var totalSilenceRemovedPct = 0.0
                var windowsSeen = 0
                var chunkIndex = 0
                val allSegments = JSONArray()

                val hwCores = Runtime.getRuntime().availableProcessors()
                val threads = max(2, min(6, if (hwCores > 2) hwCores - 2 else hwCores))

                AudioDecoder.decodeTo16kMonoStreaming(
                    audioPath = audioPath,
                    windowSeconds = 180
                ) { windowOffsetMs, pcmWindow ->
                    if (cancelFlag.get()) return@decodeTo16kMonoStreaming false

                    windowsSeen++
                    val vadJson = JSONObject(
                        nativeDetectSpeechChunks(pcmWindow, 25_000, 1_000)
                    )
                    totalSilenceRemovedPct =
                        (totalSilenceRemovedPct * (windowsSeen - 1) +
                            vadJson.optDouble("silenceRemovedPct", 0.0)) / windowsSeen
                    val vadChunks = vadJson.optJSONArray("chunks") ?: JSONArray()
                    val chunks = if (vadChunks.length() > 0 || pcmWindow.size < 1600) {
                        vadChunks
                    } else {
                        // Quiet-speech safety net: decode the window directly in 25s chunks
                        val fallback = JSONArray()
                        val winSamples = 16_000 * 25
                        val stepSamples = 16_000 * 24
                        var cursor = 0
                        while (cursor < pcmWindow.size) {
                            val end = min(pcmWindow.size, cursor + winSamples)
                            val arr = JSONArray()
                            arr.put((cursor * 1000L) / 16_000L)
                            arr.put((end * 1000L) / 16_000L)
                            arr.put(cursor)
                            arr.put(end)
                            fallback.put(arr)
                            if (end >= pcmWindow.size) break
                            cursor += stepSamples
                        }
                        fallback
                    }

                    for (i in 0 until chunks.length()) {
                        if (cancelFlag.get()) return@decodeTo16kMonoStreaming false
                        val c = chunks.getJSONArray(i)
                        val startMs = c.getLong(0) + windowOffsetMs
                        val startSample = c.getInt(2).coerceIn(0, pcmWindow.size)
                        val endSample = c.getInt(3).coerceIn(startSample, pcmWindow.size)
                        if (endSample <= startSample) continue

                        val slice = pcmWindow.copyOfRange(startSample, endSample)
                        val segsJson = JSONArray(
                            nativeTranscribeChunk(slice, startMs, language, threads)
                        )

                        for (k in 0 until segsJson.length()) {
                            val obj = segsJson.getJSONObject(k)
                            obj.put("speakerId", (chunkIndex % 2) + 1)
                            obj.put("speakerName", "المتحدث ${(chunkIndex % 2) + 1}")
                            allSegments.put(obj)
                        }
                        chunkIndex++
                        totalAudioMs = max(totalAudioMs, c.getLong(1) + windowOffsetMs)
                        val elapsedSec = max(0.1, (System.currentTimeMillis() - startWallMs) / 1000.0)
                        val speed = (totalAudioMs / 1000.0) / elapsedSec

                        val payload = mapOf(
                            "processedChunks" to chunkIndex,
                            "totalChunks" to max(chunkIndex, chunks.length()),
                            "silenceRemovedPct" to totalSilenceRemovedPct,
                            "speedMultiplier" to speed,
                            "segmentsJson" to allSegments.toString(),
                            "isCompleted" to false
                        )
                        mainHandler.post { onProgress(payload) }
                    }
                    true
                }

                val elapsedSec = max(0.1, (System.currentTimeMillis() - startWallMs) / 1000.0)
                val finalSpeed = (totalAudioMs / 1000.0) / elapsedSec
                val finalPayload = mapOf(
                    "processedChunks" to chunkIndex,
                    "totalChunks" to max(1, chunkIndex),
                    "silenceRemovedPct" to totalSilenceRemovedPct,
                    "speedMultiplier" to finalSpeed,
                    "segmentsJson" to allSegments.toString(),
                    "isCompleted" to true
                )
                mainHandler.post { onProgress(finalPayload) }
            } catch (e: Exception) {
                mainHandler.post {
                    onError(e.message ?: "خطأ أثناء النسخ المحلي")
                }
            }
        }
    }
}
