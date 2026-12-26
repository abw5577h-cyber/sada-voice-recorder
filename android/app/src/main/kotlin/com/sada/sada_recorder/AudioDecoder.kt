package com.sada.sada_recorder

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import java.io.File
import java.nio.ByteOrder
import kotlin.math.min

/**
 * Streaming Android MediaExtractor + MediaCodec decoder that converts
 * .m4a / .mp3 / .aac / .wav / .ogg files (including 3-hour lectures) into
 * mono 16 kHz Float32 PCM windows without FFmpeg bloat.
 *
 * Calls [onWindow] every [windowSeconds] so peak RAM stays tiny (< 25 MB)
 * even for 3-hour audio files!
 */
object AudioDecoder {

    private const val TARGET_SAMPLE_RATE = 16_000
    private const val TIMEOUT_US = 10_000L

    fun decodeTo16kMonoStreaming(
        audioPath: String,
        windowSeconds: Int = 180, // 3-minute streaming windows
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
        var windowBuf = FloatArray(maxWindowSamples)
        var windowLen = 0
        var windowOffsetMs = 0L
        var totalOutSamples = 0L
        var resampleCursor = 0.0
        val resampleStep = srcSampleRate.toDouble() / TARGET_SAMPLE_RATE.toDouble()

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
                        val frameCount = totalShorts / srcChannels

                        while (resampleCursor < frameCount) {
                            val frameIdx = resampleCursor.toInt()
                            var sum = 0f
                            val base = frameIdx * srcChannels
                            for (c in 0 until srcChannels) {
                                sum += shortBuf.get(base + c) / 32768.0f
                            }
                            windowBuf[windowLen++] = (sum / srcChannels).coerceIn(-1f, 1f)
                            totalOutSamples++
                            resampleCursor += resampleStep

                            if (windowLen >= maxWindowSamples) {
                                keepGoing = onWindow(windowOffsetMs, windowBuf)
                                windowOffsetMs = (totalOutSamples * 1000L) / TARGET_SAMPLE_RATE
                                windowLen = 0
                                if (!keepGoing) break
                            }
                        }
                        resampleCursor -= frameCount
                    }
                    codec.releaseOutputBuffer(outIdx, false)
                    if ((info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM) != 0) {
                        sawOutputEOS = true
                    }
                }
            }

            if (keepGoing && windowLen > 0) {
                onWindow(windowOffsetMs, windowBuf.copyOf(windowLen))
            }
        } finally {
            codec.stop()
            codec.release()
            extractor.release()
        }

        return min(durationUs / 1000L, (totalOutSamples * 1000L) / TARGET_SAMPLE_RATE)
            .let { if (it > 0) it else (totalOutSamples * 1000L) / TARGET_SAMPLE_RATE }
    }
}
