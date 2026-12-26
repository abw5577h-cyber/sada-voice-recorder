#include <jni.h>

#include <algorithm>
#include <cstring>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <vector>

#include "vad_processor.h"

#if SADA_HAS_WHISPER
#include "whisper.h"
#endif

namespace {

std::mutex g_mutex;

#if SADA_HAS_WHISPER
whisper_context* g_ctx = nullptr;
#endif

std::string jsonEscape(const std::string& s) {
    std::string out;
    out.reserve(s.size() + 8);
    for (unsigned char c : s) {
        switch (c) {
            case '\"': out += "\\\""; break;
            case '\\': out += "\\\\"; break;
            case '\b': out += "\\b"; break;
            case '\f': out += "\\f"; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (c >= 0x20) out += static_cast<char>(c);
                break;
        }
    }
    return out;
}

} // namespace

extern "C" {

JNIEXPORT jboolean JNICALL
Java_com_sada_sada_1recorder_WhisperBridge_nativeIsWhisperCompiled(
    JNIEnv*,
    jobject
) {
#if SADA_HAS_WHISPER
    return JNI_TRUE;
#else
    return JNI_FALSE;
#endif
}

JNIEXPORT jboolean JNICALL
Java_com_sada_sada_1recorder_WhisperBridge_nativeLoadModel(
    JNIEnv* env,
    jobject,
    jstring modelPathJ,
    jboolean useGpu
) {
#if SADA_HAS_WHISPER
    if (!modelPathJ) return JNI_FALSE;
    const char* path = env->GetStringUTFChars(modelPathJ, nullptr);
    if (!path) return JNI_FALSE;

    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_ctx != nullptr) {
        whisper_free(g_ctx);
        g_ctx = nullptr;
    }

    whisper_context_params cparams = whisper_context_default_params();
    cparams.use_gpu = (useGpu == JNI_TRUE);
    cparams.flash_attn = true; // Faster attention on modern ARM64/GPU
    g_ctx = whisper_init_from_file_with_params(path, cparams);
    env->ReleaseStringUTFChars(modelPathJ, path);
    return (g_ctx != nullptr) ? JNI_TRUE : JNI_FALSE;
#else
    (void)env;
    (void)modelPathJ;
    (void)useGpu;
    return JNI_FALSE;
#endif
}

JNIEXPORT void JNICALL
Java_com_sada_sada_1recorder_WhisperBridge_nativeFreeModel(
    JNIEnv*,
    jobject
) {
#if SADA_HAS_WHISPER
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_ctx != nullptr) {
        whisper_free(g_ctx);
        g_ctx = nullptr;
    }
#endif
}

/// Runs fast C++ VAD silence trimming on a Float32 16kHz mono PCM array.
/// Returns JSON: {"silenceRemovedPct":34.2,"speechMs":...,"chunks":[[startMs,endMs,startSample,endSample],...]}
JNIEXPORT jstring JNICALL
Java_com_sada_sada_1recorder_WhisperBridge_nativeDetectSpeechChunks(
    JNIEnv* env,
    jobject,
    jfloatArray pcmArray,
    jint maxChunkMs,
    jint overlapMs
) {
    if (!pcmArray) {
        return env->NewStringUTF("{\"silenceRemovedPct\":0,\"speechMs\":0,\"chunks\":[]}");
    }
    const jsize count = env->GetArrayLength(pcmArray);
    jfloat* data = env->GetFloatArrayElements(pcmArray, nullptr);

    sada::VadConfig cfg;
    cfg.sampleRate = 16000;
    cfg.maxChunkMs = std::max(5000, static_cast<int>(maxChunkMs));
    cfg.overlapMs = std::max(0, static_cast<int>(overlapMs));

    sada::VadProcessor vad(cfg);
    sada::VadStats stats;
    const auto chunks = vad.detectSpeechChunks(
        reinterpret_cast<const float*>(data),
        static_cast<size_t>(count),
        &stats
    );

    env->ReleaseFloatArrayElements(pcmArray, data, JNI_ABORT);

    std::ostringstream oss;
    oss << "{\"silenceRemovedPct\":" << stats.silenceRemovedPercent
        << ",\"totalMs\":" << stats.totalDurationMs
        << ",\"speechMs\":" << stats.speechDurationMs
        << ",\"chunks\":[";
    for (size_t i = 0; i < chunks.size(); ++i) {
        if (i > 0) oss << ",";
        oss << "[" << chunks[i].startMs << "," << chunks[i].endMs << ","
            << chunks[i].startSample << "," << chunks[i].endSample << "]";
    }
    oss << "]}";
    return env->NewStringUTF(oss.str().c_str());
}

/// Transcribes a mono 16kHz Float32 speech chunk using multi-threaded greedy
/// decoding tuned for maximum offline speed on Android CPUs.
JNIEXPORT jstring JNICALL
Java_com_sada_sada_1recorder_WhisperBridge_nativeTranscribeChunk(
    JNIEnv* env,
    jobject,
    jfloatArray pcmArray,
    jlong chunkOffsetMs,
    jstring languageJ,
    jint requestedThreads
) {
#if SADA_HAS_WHISPER
    std::lock_guard<std::mutex> lock(g_mutex);
    if (g_ctx == nullptr || !pcmArray) {
        return env->NewStringUTF("[]");
    }

    const jsize count = env->GetArrayLength(pcmArray);
    if (count <= 0) return env->NewStringUTF("[]");

    jfloat* pcm = env->GetFloatArrayElements(pcmArray, nullptr);
    const char* langPtr = languageJ ? env->GetStringUTFChars(languageJ, nullptr) : "ar";

    const int hw = static_cast<int>(std::thread::hardware_concurrency());
    const int threads = (requestedThreads > 0)
        ? static_cast<int>(requestedThreads)
        : std::max(2, std::min(6, hw > 2 ? hw - 2 : hw));

    whisper_full_params params = whisper_full_default_params(WHISPER_SAMPLING_GREEDY);
    params.n_threads = threads;
    params.language = (langPtr && langPtr[0] != '\0') ? langPtr : "auto";
    params.translate = false;
    params.no_context = true;      // Faster independent chunk decoding
    params.single_segment = false;
    params.print_progress = false;
    params.print_realtime = false;
    params.print_special = false;
    params.print_timestamps = false;
    params.greedy.best_of = 1;     // Fastest decoding path
    params.suppress_blank = true;
    params.token_timestamps = false;

    const int rc = whisper_full(
        g_ctx,
        params,
        reinterpret_cast<const float*>(pcm),
        static_cast<int>(count)
    );

    if (languageJ && langPtr) env->ReleaseStringUTFChars(languageJ, langPtr);
    env->ReleaseFloatArrayElements(pcmArray, pcm, JNI_ABORT);

    if (rc != 0) {
        return env->NewStringUTF("[]");
    }

    const int nSegs = whisper_full_n_segments(g_ctx);
    std::ostringstream oss;
    oss << "[";
    for (int i = 0; i < nSegs; ++i) {
        const char* txt = whisper_full_get_segment_text(g_ctx, i);
        const int64_t t0 = whisper_full_get_segment_t0(g_ctx, i) * 10 + chunkOffsetMs;
        const int64_t t1 = whisper_full_get_segment_t1(g_ctx, i) * 10 + chunkOffsetMs;
        if (i > 0) oss << ",";
        oss << "{\"startMs\":" << t0
            << ",\"endMs\":" << t1
            << ",\"text\":\"" << jsonEscape(txt ? txt : "") << "\"}";
    }
    oss << "]";
    return env->NewStringUTF(oss.str().c_str());
#else
    (void)env;
    (void)pcmArray;
    (void)chunkOffsetMs;
    (void)languageJ;
    (void)requestedThreads;
    return env->NewStringUTF("[]");
#endif
}

} // extern "C"
