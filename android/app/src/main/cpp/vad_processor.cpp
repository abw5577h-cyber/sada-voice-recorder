#include "vad_processor.h"

#include <algorithm>
#include <cmath>

namespace sada {

std::vector<SpeechChunk> VadProcessor::detectSpeechChunks(
    const float* pcm,
    size_t sampleCount,
    VadStats* outStats
) const {
    if (!pcm || sampleCount == 0) {
        if (outStats) *outStats = VadStats{};
        return {};
    }

    const size_t frameSamples = std::max<size_t>(
        1, static_cast<size_t>((cfg_.sampleRate * cfg_.frameMs) / 1000)
    );
    const size_t numFrames = (sampleCount + frameSamples - 1) / frameSamples;

    std::vector<float> rmsList(numFrames, 0.0f);
    std::vector<float> zcrList(numFrames, 0.0f);

    // Pass 1: Compute per-frame RMS energy and Zero-Crossing Rate.
    for (size_t f = 0; f < numFrames; ++f) {
        const size_t start = f * frameSamples;
        const size_t end = std::min(sampleCount, start + frameSamples);
        const size_t len = end - start;
        if (len == 0) continue;

        double sumSq = 0.0;
        size_t zeroCrossings = 0;
        float prev = pcm[start];
        for (size_t i = start; i < end; ++i) {
            const float x = pcm[i];
            sumSq += static_cast<double>(x) * static_cast<double>(x);
            if ((x >= 0.0f && prev < 0.0f) || (x < 0.0f && prev >= 0.0f)) {
                ++zeroCrossings;
            }
            prev = x;
        }
        rmsList[f] = std::sqrt(static_cast<float>(sumSq / static_cast<double>(len)));
        zcrList[f] = static_cast<float>(zeroCrossings) / static_cast<float>(len);
    }

    // Pass 2: Estimate adaptive noise floor from the 15th percentile (sampled fast).
    std::vector<float> sampled;
    const size_t stride = std::max<size_t>(1, numFrames / 2000);
    sampled.reserve(numFrames / stride + 1);
    for (size_t i = 0; i < numFrames; i += stride) {
        sampled.push_back(rmsList[i]);
    }
    const size_t pIdx = (sampled.size() * 15) / 100;
    std::nth_element(sampled.begin(), sampled.begin() + pIdx, sampled.end());
    const float noiseFloor = sampled.empty() ? cfg_.energyFloor : sampled[pIdx];
    const float threshold = std::max(cfg_.energyFloor, noiseFloor * cfg_.adaptiveFactor);

    // Pass 3: Classify speech frames.
    std::vector<bool> active(numFrames, false);
    for (size_t f = 0; f < numFrames; ++f) {
        active[f] = (rmsList[f] >= threshold) && (zcrList[f] <= cfg_.maxZcrSpeech);
    }

    return finalizeActiveFlags(active, frameSamples, sampleCount, outStats);
}

std::vector<SpeechChunk> VadProcessor::segmentFromProbabilities(
    const std::vector<float>& probs,
    size_t totalSamples,
    float threshold,
    VadStats* outStats
) const {
    const size_t frameSamples = std::max<size_t>(
        1, static_cast<size_t>((cfg_.sampleRate * cfg_.frameMs) / 1000)
    );
    std::vector<bool> active(probs.size(), false);
    for (size_t i = 0; i < probs.size(); ++i) {
        active[i] = probs[i] >= threshold;
    }
    return finalizeActiveFlags(active, frameSamples, totalSamples, outStats);
}

std::vector<SpeechChunk> VadProcessor::finalizeActiveFlags(
    const std::vector<bool>& activeRaw,
    size_t frameSamples,
    size_t totalSamples,
    VadStats* outStats
) const {
    const size_t numFrames = activeRaw.size();
    if (numFrames == 0) {
        if (outStats) *outStats = VadStats{};
        return {};
    }

    const size_t padFrames = static_cast<size_t>(std::max(0, cfg_.padSilenceMs / cfg_.frameMs));
    const size_t minSpeechFrames =
        static_cast<size_t>(std::max(1, cfg_.minSpeechMs / cfg_.frameMs));
    const size_t mergeGapFrames =
        static_cast<size_t>(std::max(0, cfg_.mergeGapMs / cfg_.frameMs));

    // Apply padding around active speech frames so word starts/ends stay crisp.
    std::vector<bool> padded(numFrames, false);
    for (size_t i = 0; i < numFrames; ++i) {
        if (!activeRaw[i]) continue;
        const size_t lo = (i > padFrames) ? (i - padFrames) : 0;
        const size_t hi = std::min(numFrames - 1, i + padFrames);
        for (size_t k = lo; k <= hi; ++k) {
            padded[k] = true;
        }
    }

    // Group contiguous active regions and merge gaps <= mergeGapFrames.
    struct Region {
        size_t startFrame;
        size_t endFrame; // exclusive
    };
    std::vector<Region> regions;
    size_t i = 0;
    while (i < numFrames) {
        if (!padded[i]) {
            ++i;
            continue;
        }
        const size_t start = i;
        while (i < numFrames && padded[i]) ++i;
        const size_t end = i;

        if (end - start < minSpeechFrames) continue;

        if (!regions.empty() && start <= regions.back().endFrame + mergeGapFrames) {
            regions.back().endFrame = end;
        } else {
            regions.push_back(Region{start, end});
        }
    }

    // Split long regions into <= maxChunkMs windows with overlapMs overlap.
    const size_t maxChunkSamples =
        static_cast<size_t>(cfg_.sampleRate) * static_cast<size_t>(cfg_.maxChunkMs) / 1000;
    const size_t overlapSamples =
        static_cast<size_t>(cfg_.sampleRate) * static_cast<size_t>(cfg_.overlapMs) / 1000;
    const size_t stepSamples = (maxChunkSamples > overlapSamples)
        ? (maxChunkSamples - overlapSamples)
        : maxChunkSamples;

    std::vector<SpeechChunk> chunks;
    size_t totalSpeechSamples = 0;

    for (const auto& r : regions) {
        const size_t regStart = std::min(totalSamples, r.startFrame * frameSamples);
        const size_t regEnd = std::min(totalSamples, r.endFrame * frameSamples);
        if (regEnd <= regStart) continue;
        totalSpeechSamples += (regEnd - regStart);

        size_t cursor = regStart;
        while (cursor < regEnd) {
            const size_t winEnd = std::min(regEnd, cursor + maxChunkSamples);
            chunks.push_back(SpeechChunk{
                static_cast<int64_t>((cursor * 1000ULL) / cfg_.sampleRate),
                static_cast<int64_t>((winEnd * 1000ULL) / cfg_.sampleRate),
                cursor,
                winEnd
            });
            if (winEnd >= regEnd) break;
            cursor += stepSamples;
        }
    }

    if (outStats) {
        VadStats st;
        st.totalSamples = totalSamples;
        st.speechSamples = totalSpeechSamples;
        st.totalDurationMs = static_cast<int64_t>((totalSamples * 1000ULL) / cfg_.sampleRate);
        st.speechDurationMs =
            static_cast<int64_t>((totalSpeechSamples * 1000ULL) / cfg_.sampleRate);
        st.silenceRemovedPercent = (totalSamples > 0)
            ? std::max(0.0, (1.0 - static_cast<double>(totalSpeechSamples) /
                                       static_cast<double>(totalSamples)) * 100.0)
            : 0.0;
        *outStats = st;
    }

    return chunks;
}

} // namespace sada
