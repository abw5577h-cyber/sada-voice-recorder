#pragma once

#include <cstddef>
#include <cstdint>
#include <vector>

namespace sada {

struct SpeechChunk {
    int64_t startMs;
    int64_t endMs;
    size_t startSample;
    size_t endSample;
};

struct VadStats {
    size_t totalSamples = 0;
    size_t speechSamples = 0;
    int64_t totalDurationMs = 0;
    int64_t speechDurationMs = 0;
    double silenceRemovedPercent = 0.0;
};

struct VadConfig {
    int sampleRate = 16000;
    int frameMs = 30;             // 480 samples per frame @ 16kHz
    float energyFloor = 0.002f;   // Sensitive enough for quiet phone mic speech
    float adaptiveFactor = 1.8f;  // Multiplier over estimated noise floor
    float maxZcrSpeech = 0.65f;   // Allow Arabic sibilants/fricatives without dropping speech
    int minSpeechMs = 180;        // Keep short words/replies
    int padSilenceMs = 300;       // Keep context around words
    int mergeGapMs = 700;         // Merge closely spaced phrases
    int maxChunkMs = 25000;       // 25s optimal Whisper decoding window
    int overlapMs = 1000;         // 1s overlap to avoid cutting boundary words
};

/// Fast, zero-dependency C++ Voice Activity Detector optimized for 3-hour
/// (172.8M samples @ 16 kHz) Android recordings.
///
/// Can also accept per-frame speech probabilities from Silero VAD (ONNX/GGML)
/// via [segmentFromProbabilities] when integrated.
class VadProcessor {
public:
    explicit VadProcessor(const VadConfig& config = VadConfig()) : cfg_(config) {}

    /// Scans a mono Float32 16kHz buffer and returns merged speech chunks
    /// with silence stripped and long segments split to <= maxChunkMs.
    std::vector<SpeechChunk> detectSpeechChunks(
        const float* pcm,
        size_t sampleCount,
        VadStats* outStats = nullptr
    ) const;

    /// Converts external Silero VAD frame probabilities [0.0..1.0] into
    /// Whisper-ready speech chunks (ready drop-in hook for Silero ONNX/GGML).
    std::vector<SpeechChunk> segmentFromProbabilities(
        const std::vector<float>& probs,
        size_t totalSamples,
        float threshold = 0.45f,
        VadStats* outStats = nullptr
    ) const;

private:
    VadConfig cfg_;

    std::vector<SpeechChunk> finalizeActiveFlags(
        const std::vector<bool>& active,
        size_t frameSamples,
        size_t totalSamples,
        VadStats* outStats
    ) const;
};

} // namespace sada
