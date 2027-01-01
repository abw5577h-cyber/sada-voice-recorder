package com.sada.sada_recorder

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/**
 * High-quality streaming Android MediaExtractor + MediaCodec decoder that converts
 * .wav / .m4a / .mp3 / .aac / .ogg / .flac files (including 3-hour lectures) into
 * anti-aliased mono 16 kHz Float32 PCM windows with gentle gain normalization.
 *
 * Uses box-filter averaging when downsampling (44.1/48 kHz -> 16 kHz) instead of
 * nearest-neighbor sampling so Arabic consonants (س، ش، ص، ت، ث، ط، ك، ق) stay crisp
 * and free of aliasing distortion.
 */
object AudioDecoder {

    private const val TARGET_SAMPLE_RATE = 16_000
    private const val TIMEOUT_US = 10_000L

    fun decodeTo16kMonoStreaming(
        audioPath: String,
        windowSeconds: Int = 180,
        onWindow: (windowOffsetMs: Long, pcm: FloatArray) -> Boolean
    ): Long {
        val file = File(audioPath)
        if (!file.exists()) return 0L

        val extractor = MediaExtractor()
        extractor.setDataSource(audioPath)

        var trackIndex = -1
        var inputFormat: MediaFormat? = null
        for (i in 0 until extractor.trackCount) {
            val fmt = extractor.getTrackFormat(i)
            val mime = fmt.getString(MediaFormat.KEY_MIME) ?: continue
            if (mime.startsWith("audio/")) {
                trackIndex = i
                inputFormat = fmt
                break
            }
        }
        if (trackIndex < 0 || inputFormat == null) {
            extractor.release()
            return 0L
        }

        extractor.selectTrack(trackIndex)
        val mime = inputFormat.getString(MediaFormat.KEY_MIME)!!
        val srcSampleRate = inputFormat.getInteger(MediaFormat.KEY_SAMPLE_RATE)
        val srcChannels = inputFormat.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
        val durationUs = if (inputFormat.containsKey(MediaFormat.KEY_DURATION)) {
            inputFormat.getLong(MediaFormat.KEY_DURATION)
        } else 0L

        val codec = MediaCodec.createDecoderByType(mime)
        codec.configure(inputFormat, null, null, 0)
        codec.start()

        val maxWindowSamples = TARGET_SAMPLE_RATE * windowSeconds
        val windowBuf = FloatArray(maxWindowSamples)
        var windowLen = 0
        var windowOffsetMs = 0L
        var totalOutSamples = 0L

        // Fractional anti-aliased downsampler state (box-filter average across step).
        val ratio = srcSampleRate.toDouble() / TARGET_SAMPLE_RATE.toDouble()
        var accSum = 0.0
        var accCount = 0
        var phase = 0.0
        var prevMono = 0f

        val info = MediaCodec.BufferInfo()
        var sawInputEOS = false
        var sawOutputEOS = false
        var keepGoing = true

        try {
            while (!sawOutputEOS && keepGoing) {
                if (!sawInputEOS) {
                    val inIdx = codec.dequeueInputBuffer(TIMEOUT_US)
                    if (inIdx >= 0) {
                        val inBuf = codec.getInputBuffer(inIdx) ?: continue
                        val sampleSize = extractor.readSampleData(inBuf, 0)
                        if (sampleSize < 0) {
                            codec.queueInputBuffer(
                                inIdx, 0, 0, 0,
                                MediaCodec.BUFFER_FLAG_END_OF_STREAM
                            )
                            sawInputEOS = true
                        } else {
                            codec.queueInputBuffer(
                                inIdx, 0, sampleSize,
                                extractor.sampleTime, 0
                            )
                            extractor.advance()
                        }
                    }
                }

                val outIdx = codec.dequeueOutputBuffer(info, TIMEOUT_US)
                if (outIdx >= 0) {
                    val outBuf = codec.getOutputBuffer(outIdx)
                    if (outBuf != null && info.size > 0) {
                        outBuf.position(info.offset)
                        outBuf.limit(info.offset + info.size)
                        outBuf.order(ByteOrder.LITTLE_ENDIAN)
                        val shortBuf = outBuf.asShortBuffer()
                        val totalShorts = shortBuf.remaining()
                        val frameCount = totalShorts / max(1, srcChannels)

                        for (f in 0 until frameCount) {
                            var sum = 0f
                            val base = f * srcChannels
                            for (c in 0 until srcChannels) {
                                sum += shortBuf.get(base + c) / 32768.0f
                            }
                            val mono = (sum / srcChannels).coerceIn(-1f, 1f)

                            if (ratio >= 1.0) {
                                // Anti-aliased box-filter downsampling
                                accSum += mono
                                accCount++
                                phase += 1.0
                                if (phase >= ratio) {
                                    phase -= ratio
                                    val outSample = (accSum / max(1, accCount)).toFloat()
                                    accSum = 0.0
                                    accCount = 0
                                    windowBuf[windowLen++] = outSample.coerceIn(-1f, 1f)
                                    totalOutSamples++
                                    if (windowLen >= maxWindowSamples) {
                                        normalizeGainInPlace(windowBuf, windowLen)
                                        keepGoing = onWindow(windowOffsetMs, windowBuf)
                                        windowOffsetMs = (totalOutSamples * 1000L) / TARGET_SAMPLE_RATE
                                        windowLen = 0
                                        if (!keepGoing) break
                                    }
                                }
                            } else {
                                // Linear interpolation upsampling (rare: e.g. 8kHz -> 16kHz)
                                while (phase < 1.0) {
                                    val outSample = (prevMono + (mono - prevMono) * phase.toFloat())
                                    windowBuf[windowLen++] = outSample.coerceIn(-1f, 1f)
                                    totalOutSamples++
                                    phase += ratio
                                    if (windowLen >= maxWindowSamples) {
                                        normalizeGainInPlace(windowBuf, windowLen)
                                        keepGoing = onWindow(windowOffsetMs, windowBuf)
                                        windowOffsetMs = (totalOutSamples * 1000L) / TARGET_SAMPLE_RATE
                                        windowLen = 0
                                        if (!keepGoing) break
                                    }
                                }
                                phase -= 1.0
                                prevMono = mono
                                if (!keepGoing) break
                            }
                        }
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        sawOutputEOS = true
                    }
                }
            }

            if (keepGoing && windowLen > 0) {
                val tail = windowBuf.copyOf(windowLen)
                normalizeGainInPlace(tail, tail.size)
                onWindow(windowOffsetMs, tail)
            }
        } finally {
            try { codec.stop() } catch (_: Exception) {}
            try { codec.release() } catch (_: Exception) {}
            try { extractor.release() } catch (_: Exception) {}
        }

        val computedMs = (totalOutSamples * 1000L) / TARGET_SAMPLE_RATE
        return if (durationUs > 0) min(durationUs / 1000L, computedMs).let { if (it > 0) it else computedMs } else computedMs
    }

    /** Gently boosts quiet mic recordings (max 4.5x) without amplifying pure silence. */
    fun normalizeGainInPlace(pcm: FloatArray, length: Int) {
        if (length <= 0) return
        var peak = 0f
        for (i in 0 until length) {
            val a = abs(pcm[i])
            if (a > peak) peak = a
        }
        if (peak in 0.015f..0.45f) {
            val gain = min(4.5f, 0.78f / peak)
            for (i in 0 until length) {
                pcm[i] = (pcm[i] * gain).coerceIn(-1f, 1f)
            }
        }
    }
}
