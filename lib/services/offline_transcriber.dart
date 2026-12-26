import 'dart:async';
import 'dart:math';

import '../models/recording.dart';

/// Describes a single speech chunk queued for ultra-fast offline STT decoding.
class AudioChunkSpec {
  final int index;
  final int startMs;
  final int endMs;
  final bool hasSpeech;

  const AudioChunkSpec({
    required this.index,
    required this.startMs,
    required this.endMs,
    this.hasSpeech = true,
  });

  int get durationMs => endMs - startMs;
}

class TranscriptionProgress {
  final int processedChunks;
  final int totalChunks;
  final String stageLabel;
  final double speedMultiplier;
  final List<TranscriptSegment> partialSegments;
  final bool isCompleted;
  final bool usesPreviewFallback;

  const TranscriptionProgress({
    required this.processedChunks,
    required this.totalChunks,
    required this.stageLabel,
    required this.speedMultiplier,
    required this.partialSegments,
    this.isCompleted = false,
    this.usesPreviewFallback = false,
  });

  double get fraction =>
      totalChunks == 0 ? 0.0 : (processedChunks / totalChunks).clamp(0.0, 1.0);
}

/// Plans overlapping audio chunks for up to 3-hour (10,800,000 ms) recordings.
/// Defaults to 25s window + 1s overlap so words at segment boundaries are never cut.
class VadChunkPlanner {
  static const int maxSupportedDurationMs = 10_800_000; // 3 hours

  static List<AudioChunkSpec> plan({
    required int totalDurationMs,
    int chunkWindowMs = 25_000,
    int overlapMs = 1_000,
  }) {
    final safeTotal = min(maxSupportedDurationMs, max(0, totalDurationMs));
    if (safeTotal == 0) return const [];
    final step = max(1_000, chunkWindowMs - overlapMs);
    final chunks = <AudioChunkSpec>[];
    var start = 0;
    var index = 0;
    while (start < safeTotal) {
      final end = min(safeTotal, start + chunkWindowMs);
      chunks.add(AudioChunkSpec(index: index, startMs: start, endMs: end));
      if (end >= safeTotal) break;
      start += step;
      index++;
    }
    return chunks;
  }
}

/// Contract for pluggable free offline STT engines:
/// - whisper.cpp (Q5_1 ARM64 NEON via FFI/JNI)
/// - sherpa-onnx (Zipformer / SenseVoice INT8 via ONNX Runtime Mobile)
abstract class OfflineSttEngine {
  String get engineId;
  bool get isNativeModelLoaded;

  Future<List<TranscriptSegment>> transcribeChunk({
    required String audioPath,
    required AudioChunkSpec chunk,
    String languageCode = 'ar',
  });
}

/// Adapter stub showing exact integration boundary for `whisper.cpp` or `sherpa-onnx`
/// once the user attaches the native library (`libwhisper.so` / `libsherpa-onnx-jni.so`)
/// and imports a quantized model binary (`.bin` / `.onnx`) into app storage.
class NativeOfflineEngineAdapter implements OfflineSttEngine {
  @override
  final String engineId;
  final String? modelFilePath;

  const NativeOfflineEngineAdapter({
    required this.engineId,
    this.modelFilePath,
  });

  @override
  bool get isNativeModelLoaded =>
      modelFilePath != null && modelFilePath!.isNotEmpty;

  @override
  Future<List<TranscriptSegment>> transcribeChunk({
    required String audioPath,
    required AudioChunkSpec chunk,
    String languageCode = 'ar',
  }) async {
    throw UnsupportedError(
      'يتطلب التشغيل الفعلي لمحرك $engineId ربط مكتبة C++/JNI (whisper.cpp أو sherpa-onnx) واستيراد ملف النموذج المحلي.',
    );
  }
}

/// Orchestrates chunked transcription across recordings up to 3 hours,
/// emitting live progress so users can read partial results immediately.
class OfflineTranscriptionPipeline {
  Stream<TranscriptionProgress> runChunkedJob({
    required RecordingItem recording,
    required OfflineModelPack model,
    OfflineSttEngine? nativeEngine,
  }) async* {
    final chunks = VadChunkPlanner.plan(totalDurationMs: recording.durationMs);
    if (chunks.isEmpty) {
      yield const TranscriptionProgress(
        processedChunks: 0,
        totalChunks: 0,
        stageLabel: 'لا يوجد صوت كافٍ للمعالجة',
        speedMultiplier: 0,
        partialSegments: [],
        isCompleted: true,
      );
      return;
    }

    final hasNative =
        nativeEngine != null && nativeEngine.isNativeModelLoaded && recording.filePath != null;

    if (!hasNative) {
      // Honest offline preview mode when no native .bin/.onnx model is bundled in APK.
      final collected = <TranscriptSegment>[];
      final sampleTotal = min(chunks.length, 6);
      for (var i = 0; i < sampleTotal; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 220));
        final c = chunks[i];
        collected.add(
          TranscriptSegment(
            speakerId: (i % 2) + 1,
            speakerName: 'المتحدث ${(i % 2) + 1}',
            startMs: c.startMs,
            endMs: c.endMs,
            text:
                'مقطع تجريبي (${i + 1}/$sampleTotal): جاهز للنسخ الفعلي فور استيراد ملف النموذج ${model.expectedFileName} وتفعيل مكتبة ${model.family}.',
          ),
        );
        yield TranscriptionProgress(
          processedChunks: i + 1,
          totalChunks: sampleTotal,
          stageLabel: 'محاكاة تقسيم Silero VAD (${chunks.length} شريحة لـ ${formatMs(recording.durationMs)})',
          speedMultiplier: model.baseSpeedMultiplier,
          partialSegments: List<TranscriptSegment>.unmodifiable(collected),
          isCompleted: i + 1 == sampleTotal,
          usesPreviewFallback: true,
        );
      }
      return;
    }

    final collected = <TranscriptSegment>[];
    final sw = Stopwatch()..start();
    for (var i = 0; i < chunks.length; i++) {
      final chunk = chunks[i];
      final segs = await nativeEngine.transcribeChunk(
        audioPath: recording.filePath!,
        chunk: chunk,
      );
      collected.addAll(segs);
      final processedAudioSec = chunk.endMs / 1000.0;
      final elapsedSec = max(0.05, sw.elapsedMilliseconds / 1000.0);
      yield TranscriptionProgress(
        processedChunks: i + 1,
        totalChunks: chunks.length,
        stageLabel: 'نسخ الشريحة ${i + 1} من ${chunks.length} عبر ${model.name}',
        speedMultiplier: processedAudioSec / elapsedSec,
        partialSegments: List<TranscriptSegment>.unmodifiable(collected),
        isCompleted: i + 1 == chunks.length,
      );
    }
  }

  /// Export helpers (TXT, SRT subtitles, VTT, Markdown).
  static String exportTxt(RecordingItem rec) {
    final buf = StringBuffer()
      ..writeln(rec.title)
      ..writeln('المدة: ${formatMs(rec.durationMs)} | التاريخ: ${rec.dateLabel}')
      ..writeln('---');
    for (final s in rec.segments) {
      buf.writeln('[${s.formattedStart}] ${s.speakerName}: ${s.text}');
    }
    return buf.toString();
  }

  static String exportSrt(List<TranscriptSegment> segments) {
    final buf = StringBuffer();
    for (var i = 0; i < segments.length; i++) {
      final s = segments[i];
      buf
        ..writeln('${i + 1}')
        ..writeln('${formatSrtTime(s.startMs)} --> ${formatSrtTime(s.endMs)}')
        ..writeln('${s.speakerName}: ${s.text}')
        ..writeln();
    }
    return buf.toString().trimRight();
  }

  static String exportVtt(List<TranscriptSegment> segments) {
    final buf = StringBuffer('WEBVTT\n\n');
    for (final s in segments) {
      buf
        ..writeln('${formatVttTime(s.startMs)} --> ${formatVttTime(s.endMs)}')
        ..writeln('<v ${s.speakerName}>${s.text}')
        ..writeln();
    }
    return buf.toString().trimRight();
  }

  static String exportMarkdown(RecordingItem rec) {
    final buf = StringBuffer()
      ..writeln('# ${rec.title}')
      ..writeln()
      ..writeln('- **المدة:** ${formatMs(rec.durationMs)}')
      ..writeln('- **الوضع:** ${rec.mode.arabicLabel}')
      ..writeln('- **التاريخ:** ${rec.dateLabel}')
      ..writeln();

    if (rec.summary != null) {
      buf.writeln('## الملخص التنفيذي');
      for (final b in rec.summary!.executiveBullets) {
        buf.writeln('- $b');
      }
      if (rec.summary!.actionItems.isNotEmpty) {
        buf
          ..writeln()
          ..writeln('## المهام والقرارات');
        for (final a in rec.summary!.actionItems) {
          buf.writeln('- [ ] $a');
        }
      }
      buf.writeln();
    }

    buf.writeln('## النص الكامل');
    for (final s in rec.segments) {
      buf.writeln('**${s.speakerName}** (`${s.formattedStart}`): ${s.text}\n');
    }
    return buf.toString().trimRight();
  }
}

/// Parallel worker scheduler that maximizes throughput on multi-core ARM64
/// Android CPUs (e.g. 2–4 concurrent quantized chunk workers while keeping UI responsive).
class TurboBatchScheduler {
  /// Splits planned chunks into balanced batches for concurrent execution
  /// across available performance cores (reserving cores for UI & audio I/O).
  static List<List<AudioChunkSpec>> shardForWorkers({
    required List<AudioChunkSpec> chunks,
    int maxWorkers = 4,
  }) {
    final safeWorkers = max(1, min(maxWorkers, chunks.length));
    final buckets = List.generate(safeWorkers, (_) => <AudioChunkSpec>[]);
    for (var i = 0; i < chunks.length; i++) {
      buckets[i % safeWorkers].add(chunks[i]);
    }
    return buckets.where((b) => b.isNotEmpty).toList();
  }

  /// Executes [worker] across [chunks] with bounded concurrency and returns
  /// merged transcript segments strictly sorted by `startMs`.
  static Future<List<TranscriptSegment>> runParallel({
    required List<AudioChunkSpec> chunks,
    required int concurrency,
    required Future<List<TranscriptSegment>> Function(AudioChunkSpec chunk)
        worker,
  }) async {
    if (chunks.isEmpty) return const [];
    final safeConcurrency = max(1, min(concurrency, chunks.length));
    final results = <TranscriptSegment>[];
    var cursor = 0;

    Future<void> runLane() async {
      while (true) {
        final idx = cursor++;
        if (idx >= chunks.length) break;
        final segs = await worker(chunks[idx]);
        results.addAll(segs);
      }
    }

    await Future.wait(List.generate(safeConcurrency, (_) => runLane()));
    results.sort((a, b) => a.startMs.compareTo(b.startMs));
    return results;
  }
}
