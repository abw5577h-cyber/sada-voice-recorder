import 'dart:async';

import 'package:flutter/services.dart';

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

class NativeAudioBridge {
  static const MethodChannel _channel = MethodChannel('com.sada.recorder/audio');
  static const EventChannel _ampChannel =
      EventChannel('com.sada.recorder/amplitude');

  Stream<AmplitudeEvent>? _ampStream;

  Stream<AmplitudeEvent> get amplitudeStream {
    _ampStream ??= _ampChannel.receiveBroadcastStream().map((event) {
      final map = Map<String, dynamic>.from(event as Map);
      return AmplitudeEvent(
        amplitude: (map['amplitude'] as num?)?.toDouble() ?? 0.0,
        elapsedMs: (map['elapsedMs'] as num?)?.toInt() ?? 0,
        isPaused: (map['isPaused'] as bool?) ?? false,
        maxDurationReached: map['event'] == 'max_duration_reached',
      );
    });
    return _ampStream!;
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
  }) async {
    try {
      return await _channel.invokeMethod<bool>('startRecording', {
            'filePath': filePath,
            'sampleRate': sampleRate,
            'bitRate': bitRate,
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
      final raw = await _channel.invokeMapMethod<String, dynamic>('stopRecording');
      return raw;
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

  Future<Map<String, dynamic>?> getWhisperStatus() async {
    try {
      return await _channel.invokeMapMethod<String, dynamic>('getWhisperStatus');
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
