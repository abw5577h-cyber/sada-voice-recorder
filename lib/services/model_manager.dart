import '../models/recording.dart';

/// Catalog of free, open-source offline models supported by Sada Voice Recorder.
/// Models are imported once from local storage or downloaded in a dedicated setup flow,
/// then run 100% offline forever.
class ModelManager {
  static const List<OfflineModelPack> catalog = [
    OfflineModelPack(
      id: 'whisper-tiny-q5',
      name: 'Whisper Tiny (Q5_1)',
      family: 'whisper.cpp',
      languages: 'متعدد اللغات + العربية',
      sizeMb: 32,
      ramMb: 180,
      baseSpeedMultiplier: 22.0,
      expectedFileName: 'ggml-tiny-q5_1.bin',
      description: 'الأسرع للأجهزة الاقتصادية والتسجيلات الواضحة جداً حتى 3 ساعات.',
    ),
    OfflineModelPack(
      id: 'whisper-base-q5',
      name: 'Whisper Base (Q5_1)',
      family: 'whisper.cpp',
      languages: 'عربي / إنجليزي متوازن',
      sizeMb: 60,
      ramMb: 290,
      baseSpeedMultiplier: 12.5,
      expectedFileName: 'ggml-base-q5_1.bin',
      description: 'الخيار الموصى به يومياً: سرعة فائقة ودقة جيدة للمحاضرات والاجتماعات.',
    ),
    OfflineModelPack(
      id: 'whisper-small-q5',
      name: 'Whisper Small (Q5_1)',
      family: 'whisper.cpp',
      languages: 'أفضل دقة للعربية واللهجات',
      sizeMb: 185,
      ramMb: 620,
      baseSpeedMultiplier: 5.8,
      expectedFileName: 'ggml-small-q5_1.bin',
      description: 'دقة ممتازة في المصطلحات التقنية والمحاضرات الجامعية الطويلة.',
    ),
    OfflineModelPack(
      id: 'sherpa-zipformer-int8',
      name: 'Sherpa-ONNX Zipformer INT8',
      family: 'sherpa-onnx',
      languages: 'فائق السرعة (بث حي)',
      sizeMb: 75,
      ramMb: 240,
      baseSpeedMultiplier: 20.0,
      expectedFileName: 'sherpa-zipformer-int8.onnx',
      description: 'مناسب لوضع «تحويل لنص» الحي أثناء التسجيل مع استهلاك منخفض للبطارية.',
    ),
    OfflineModelPack(
      id: 'qwen25-1.5b-q4',
      name: 'Qwen2.5-1.5B Instruct (Q4_K_M)',
      family: 'llama.cpp',
      languages: 'تلخيص توليدي AI محلي',
      sizeMb: 980,
      ramMb: 1400,
      baseSpeedMultiplier: 24.0,
      expectedFileName: 'qwen2.5-1.5b-instruct-q4_k_m.gguf',
      description: 'اختياري لتلخيص Map-Reduce عميق (التلخيص الفوري TextRank مدمج مجاناً بحجم 0 MB).',
      isSummarizer: true,
    ),
  ];

  static OfflineModelPack byId(String id) {
    return catalog.firstWhere(
      (m) => m.id == id,
      orElse: () => catalog[1], // Whisper Base Q5 default
    );
  }

  /// Estimates AAC-LC 48kbps file size in MB for a given duration in minutes.
  static double estimateAudioMb(int minutes) => minutes * 0.36;

  /// Estimates transcription duration in minutes after Silero VAD silence removal (~26%).
  static double estimateTranscribeMinutes({
    required int durationMinutes,
    required OfflineModelPack model,
    double cpuFactor = 1.0,
  }) {
    final effectiveSpeechMins = durationMinutes * 0.74;
    return effectiveSpeechMins / (model.baseSpeedMultiplier * cpuFactor);
  }
}
