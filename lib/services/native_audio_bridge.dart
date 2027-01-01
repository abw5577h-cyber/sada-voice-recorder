import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';

import '../models/recording.dart';

class AmplitudeEvent {
  final double amplitude;
  final int elapsedMs;
  final bool isPaused;
  final bool maxDurationReached;

  const AmplitudeEvent({
    required this.amplitude,
    required this.elapsedMs,
    required this.isPaused,
    this.maxDurationReached = false,
  });
}

class NativeWhisperEvent {
  final int processedChunks;
  final int totalChunks;
  final double silenceRemovedPct;
  final double speedMultiplier;
  final List<TranscriptSegment> segments;
  final bool isCompleted;
  final String? errorMessage;

  const NativeWhisperEvent({
    this.processedChunks = 0,
    this.totalChunks = 0,
    this.silenceRemovedPct = 0.0,
    this.speedMultiplier = 0.0,
    this.segments = const [],
    this.isCompleted = false,
    this.errorMessage,
  });

  bool get isError => errorMessage != null;
  double get fraction =>
      totalChunks <= 0 ? 0.0 : (processedChunks / totalChunks).clamp(0.0, 1.0);
}

class WhisperEngineStatus {
  final bool nativeLibAvailable;
  final bool whisperCompiled;
  final String? loadedModelPath;
  final int cpuCores;
  final int recommendedThreads;

  const WhisperEngineStatus({
    required this.nativeLibAvailable,
    required this.whisperCompiled,
    required this.loadedModelPath,
    required this.cpuCores,
    required this.recommendedThreads,
  });

  bool get isReadyToTranscribe =>
      nativeLibAvailable && whisperCompiled && (loadedModelPath?.isNotEmpty ?? false);

  factory WhisperEngineStatus.fromMap(Map<String, dynamic>? map) {
    if (map == null) {
      return const WhisperEngineStatus(
        nativeLibAvailable: false,
        whisperCompiled: false,
        loadedModelPath: null,
        cpuCores: 0,
        recommendedThreads: 2,
      );
    }
    return WhisperEngineStatus(
      nativeLibAvailable: (map['nativeLibAvailable'] as bool?) ?? false,
      whisperCompiled: (map['whisperCompiled'] as bool?) ?? false,
      loadedModelPath: map['loadedModelPath'] as String?,
      cpuCores: (map['cpuCores'] as num?)?.toInt() ?? 0,
      recommendedThreads: (map['recommendedThreads'] as num?)?.toInt() ?? 2,
    );
  }
}

class NativeAudioBridge {
  static const MethodChannel _channel = MethodChannel('com.sada.recorder/audio');
  static const EventChannel _ampChannel =
      EventChannel('com.sada.recorder/amplitude');

  Stream<Map<String, dynamic>>? _rawBroadcast;
  Stream<AmplitudeEvent>? _ampStream;
  Stream<NativeWhisperEvent>? _whisperStream;

  /// Single shared broadcast stream from the native EventChannel so both
  /// RecordScreen and SummaryScreen can listen simultaneously without conflicts.
  Stream<Map<String, dynamic>> get rawEventStream {
    _rawBroadcast ??= _ampChannel
        .receiveBroadcastStream()
        .map((event) => Map<String, dynamic>.from(event as Map))
        .asBroadcastStream();
    return _rawBroadcast!;
  }

  Stream<AmplitudeEvent> get amplitudeStream {
    _ampStream ??= rawEventStream
        .where((map) {
          final ev = map['event'];
          return ev != 'whisper_progress' &&
              ev != 'whisper_error' &&
              ev != 'live_transcript';
        })
        .map(
          (map) => AmplitudeEvent(
            amplitude: (map['amplitude'] as num?)?.toDouble() ?? 0.0,
            elapsedMs: (map['elapsedMs'] as num?)?.toInt() ?? 0,
            isPaused: (map['isPaused'] as bool?) ?? false,
            maxDurationReached: map['event'] == 'max_duration_reached',
          ),
        );
    return _ampStream!;
  }

  Stream<List<TranscriptSegment>>? _liveTranscriptStream;

  /// Real-time Arabic transcript segments emitted during Interview and Speech-to-Text recording.
  Stream<List<TranscriptSegment>> get liveTranscriptStream {
    _liveTranscriptStream ??= rawEventStream
        .where((map) => map['event'] == 'live_transcript')
        .map((map) {
          final raw = map['segmentsJson'] as String? ?? '[]';
          return parseSegmentsJson(raw);
        });
    return _liveTranscriptStream!;
  }

  static List<TranscriptSegment> parseSegmentsJson(String raw) {
    final parsed = <TranscriptSegment>[];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      for (final item in list) {
        if (item is Map) {
          parsed.add(
            TranscriptSegment.fromJson(Map<String, dynamic>.from(item)),
          );
        }
      }
    } catch (_) {}
    return parsed;
  }

  Stream<NativeWhisperEvent> get whisperEventStream {
    _whisperStream ??= rawEventStream
        .where((map) {
          final ev = map['event'];
          return ev == 'whisper_progress' || ev == 'whisper_error';
        })
        .map((map) {
          if (map['event'] == 'whisper_error') {
            return NativeWhisperEvent(
              errorMessage: (map['message'] as String?) ?? 'خطأ أثناء النسخ المحلي',
            );
          }
          final segsRaw = map['segmentsJson'] as String? ?? '[]';
          return NativeWhisperEvent(
            processedChunks: (map['processedChunks'] as num?)?.toInt() ?? 0,
            totalChunks: (map['totalChunks'] as num?)?.toInt() ?? 0,
            silenceRemovedPct:
                (map['silenceRemovedPct'] as num?)?.toDouble() ?? 0.0,
            speedMultiplier: (map['speedMultiplier'] as num?)?.toDouble() ?? 0.0,
            segments: parseSegmentsJson(segsRaw),
            isCompleted: (map['isCompleted'] as bool?) ?? false,
          );
        });
    return _whisperStream!;
  }

  Future<String?> getStorageDir() async {
    try {
      return await _channel.invokeMethod<String>('getStorageDir');
    } catch (_) {
      return null;
    }
  }

  Future<bool> requestPermissions() async {
    try {
      return await _channel.invokeMethod<bool>('requestPermissions') ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startRecording({
    required String filePath,
    int sampleRate = 16000,
    int bitRate = 48000,
    bool liveTranscribe = false,
    bool interviewMode = false,
    String language = 'ar',
  }) async {
    try {
      return await _channel.invokeMethod<bool>('startRecording', {
            'filePath': filePath,
            'sampleRate': sampleRate,
            'bitRate': bitRate,
            'liveTranscribe': liveTranscribe,
            'interviewMode': interviewMode,
            'language': language,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteAudioFile(String filePath) async {
    try {
      return await _channel.invokeMethod<bool>('deleteAudioFile', {
            'filePath': filePath,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> pauseRecording() async {
    try {
      await _channel.invokeMethod<bool>('pauseRecording');
    } catch (_) {}
  }

  Future<void> resumeRecording() async {
    try {
      await _channel.invokeMethod<bool>('resumeRecording');
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> stopRecording() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('stopRecording');
    } catch (_) {
      return null;
    }
  }

  Future<int?> play({
    required String filePath,
    int positionMs = 0,
    double speed = 1.0,
  }) async {
    try {
      return await _channel.invokeMethod<int>('play', {
        'filePath': filePath,
        'positionMs': positionMs,
        'speed': speed,
      });
    } catch (_) {
      return null;
    }
  }

  Future<void> pausePlayback() async {
    try {
      await _channel.invokeMethod<int>('pausePlayback');
    } catch (_) {}
  }

  Future<void> seekTo(int positionMs) async {
    try {
      await _channel.invokeMethod<bool>('seekTo', {'positionMs': positionMs});
    } catch (_) {}
  }

  Future<void> setSpeed(double speed) async {
    try {
      await _channel.invokeMethod<bool>('setSpeed', {'speed': speed});
    } catch (_) {}
  }

  Future<Map<String, dynamic>?> pickAudioFile() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('pickAudioFile');
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> pickModelFile() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('pickModelFile');
    } catch (_) {
      return null;
    }
  }

  Future<WhisperEngineStatus> getWhisperStatus() async {
    try {
      final raw =
          await _channel.invokeMapMethod<String, dynamic>('getWhisperStatus');
      return WhisperEngineStatus.fromMap(raw);
    } catch (_) {
      return WhisperEngineStatus.fromMap(null);
    }
  }

  /// Copies the bundled offline ggml-tiny-q5_1.bin from APK assets into app
  /// storage (once) and loads it immediately so transcription works out of the box.
  Future<String?> ensureBundledModel() async {
    try {
      return await _channel.invokeMethod<String>('ensureBundledModel');
    } catch (_) {
      return null;
    }
  }

  Future<bool> loadWhisperModel(String modelPath, {bool useGpu = true}) async {
    try {
      return await _channel.invokeMethod<bool>('loadWhisperModel', {
            'modelPath': modelPath,
            'useGpu': useGpu,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> transcribeFileNative({
    required String audioPath,
    String language = 'ar',
  }) async {
    try {
      return await _channel.invokeMethod<bool>('transcribeFileNative', {
            'audioPath': audioPath,
            'language': language,
          }) ??
          false;
    } catch (_) {
      return false;
    }
  }

  Future<void> cancelTranscription() async {
    try {
      await _channel.invokeMethod<bool>('cancelTranscription');
    } catch (_) {}
  }
}
