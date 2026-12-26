import 'dart:convert';

enum RecordingMode {
  standard('قياسي'),
  interview('مقابلة'),
  speechToText('تحويل لنص');

  final String arabicLabel;
  const RecordingMode(this.arabicLabel);

  static RecordingMode fromName(String? value) {
    return RecordingMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RecordingMode.standard,
    );
  }
}

class TranscriptSegment {
  final int speakerId;
  final String speakerName;
  final int startMs;
  final int endMs;
  final String text;

  const TranscriptSegment({
    required this.speakerId,
    required this.speakerName,
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  String get formattedStart => formatMs(startMs);
  String get formattedEnd => formatMs(endMs);

  Map<String, dynamic> toJson() => {
        'speakerId': speakerId,
        'speakerName': speakerName,
        'startMs': startMs,
        'endMs': endMs,
        'text': text,
      };

  factory TranscriptSegment.fromJson(Map<String, dynamic> json) =>
      TranscriptSegment(
        speakerId: (json['speakerId'] as num?)?.toInt() ?? 1,
        speakerName: (json['speakerName'] as String?) ?? 'المتحدث 1',
        startMs: (json['startMs'] as num?)?.toInt() ?? 0,
        endMs: (json['endMs'] as num?)?.toInt() ?? 0,
        text: (json['text'] as String?) ?? '',
      );
}

class SummaryResult {
  final List<String> executiveBullets;
  final List<String> actionItems;
  final List<String> keywords;
  final int originalWords;
  final int summaryWords;
  final int compressionPercent;
  final double elapsedMs;
  final String engineLabel;

  const SummaryResult({
    required this.executiveBullets,
    required this.actionItems,
    required this.keywords,
    required this.originalWords,
    required this.summaryWords,
    required this.compressionPercent,
    required this.elapsedMs,
    this.engineLabel = 'TextRank محلي (بدون إنترنت)',
  });

  Map<String, dynamic> toJson() => {
        'executiveBullets': executiveBullets,
        'actionItems': actionItems,
        'keywords': keywords,
        'originalWords': originalWords,
        'summaryWords': summaryWords,
        'compressionPercent': compressionPercent,
        'elapsedMs': elapsedMs,
        'engineLabel': engineLabel,
      };

  factory SummaryResult.fromJson(Map<String, dynamic> json) => SummaryResult(
        executiveBullets: List<String>.from(json['executiveBullets'] ?? const []),
        actionItems: List<String>.from(json['actionItems'] ?? const []),
        keywords: List<String>.from(json['keywords'] ?? const []),
        originalWords: (json['originalWords'] as num?)?.toInt() ?? 0,
        summaryWords: (json['summaryWords'] as num?)?.toInt() ?? 0,
        compressionPercent: (json['compressionPercent'] as num?)?.toInt() ?? 0,
        elapsedMs: (json['elapsedMs'] as num?)?.toDouble() ?? 0.0,
        engineLabel: (json['engineLabel'] as String?) ?? 'TextRank محلي (بدون إنترنت)',
      );
}

class RecordingItem {
  final String id;
  final String title;
  final String groupLabel;
  final String dateLabel;
  final String? filePath;
  final int durationMs;
  final int sizeBytes;
  final RecordingMode mode;
  final List<int> bookmarksMs;
  final List<TranscriptSegment> segments;
  final SummaryResult? summary;
  final bool isTranscribed;
  final String speedLabel;
  final bool isDemoData;

  const RecordingItem({
    required this.id,
    required this.title,
    required this.groupLabel,
    required this.dateLabel,
    required this.filePath,
    required this.durationMs,
    required this.sizeBytes,
    required this.mode,
    this.bookmarksMs = const [],
    this.segments = const [],
    this.summary,
    this.isTranscribed = false,
    this.speedLabel = '-',
    this.isDemoData = false,
  });

  double get sizeMb => sizeBytes / (1024 * 1024);

  String get fullTranscriptText => segments.map((s) => s.text).join(' ');

  String get previewSnippet {
    if (segments.isNotEmpty) {
      return segments.first.text;
    }
    return 'تسجيل صوتي جاهز للنسخ والتلخيص بدون إنترنت...';
  }

  RecordingItem copyWith({
    String? title,
    String? filePath,
    int? durationMs,
    int? sizeBytes,
    RecordingMode? mode,
    List<int>? bookmarksMs,
    List<TranscriptSegment>? segments,
    SummaryResult? summary,
    bool? isTranscribed,
    String? speedLabel,
    bool? isDemoData,
  }) {
    return RecordingItem(
      id: id,
      title: title ?? this.title,
      groupLabel: groupLabel,
      dateLabel: dateLabel,
      filePath: filePath ?? this.filePath,
      durationMs: durationMs ?? this.durationMs,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      mode: mode ?? this.mode,
      bookmarksMs: bookmarksMs ?? this.bookmarksMs,
      segments: segments ?? this.segments,
      summary: summary ?? this.summary,
      isTranscribed: isTranscribed ?? this.isTranscribed,
      speedLabel: speedLabel ?? this.speedLabel,
      isDemoData: isDemoData ?? this.isDemoData,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'groupLabel': groupLabel,
        'dateLabel': dateLabel,
        'filePath': filePath,
        'durationMs': durationMs,
        'sizeBytes': sizeBytes,
        'mode': mode.name,
        'bookmarksMs': bookmarksMs,
        'segments': segments.map((s) => s.toJson()).toList(),
        'summary': summary?.toJson(),
        'isTranscribed': isTranscribed,
        'speedLabel': speedLabel,
        'isDemoData': isDemoData,
      };

  factory RecordingItem.fromJson(Map<String, dynamic> json) => RecordingItem(
        id: json['id'] as String,
        title: json['title'] as String,
        groupLabel: (json['groupLabel'] as String?) ?? 'اليوم',
        dateLabel: (json['dateLabel'] as String?) ?? '',
        filePath: json['filePath'] as String?,
        durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
        sizeBytes: (json['sizeBytes'] as num?)?.toInt() ?? 0,
        mode: RecordingMode.fromName(json['mode'] as String?),
        bookmarksMs: List<int>.from(
          (json['bookmarksMs'] as List? ?? const []).map((e) => (e as num).toInt()),
        ),
        segments: (json['segments'] as List? ?? const [])
            .map((e) => TranscriptSegment.fromJson(e as Map<String, dynamic>))
            .toList(),
        summary: json['summary'] != null
            ? SummaryResult.fromJson(json['summary'] as Map<String, dynamic>)
            : null,
        isTranscribed: (json['isTranscribed'] as bool?) ?? false,
        speedLabel: (json['speedLabel'] as String?) ?? '-',
        isDemoData: (json['isDemoData'] as bool?) ?? false,
      );

  static String encodeList(List<RecordingItem> items) =>
      jsonEncode(items.map((e) => e.toJson()).toList());

  static List<RecordingItem> decodeList(String raw) {
    final decoded = jsonDecode(raw) as List<dynamic>;
    return decoded
        .map((e) => RecordingItem.fromJson(e as Map<String, dynamic>))
        .toList();
  }
}

class OfflineModelPack {
  final String id;
  final String name;
  final String family;
  final String languages;
  final int sizeMb;
  final int ramMb;
  final double baseSpeedMultiplier;
  final String description;
  final String expectedFileName;
  final bool isSummarizer;

  const OfflineModelPack({
    required this.id,
    required this.name,
    required this.family,
    required this.languages,
    required this.sizeMb,
    required this.ramMb,
    required this.baseSpeedMultiplier,
    required this.description,
    required this.expectedFileName,
    this.isSummarizer = false,
  });
}

String formatMs(int ms, {bool showTenths = false}) {
  final clamped = ms < 0 ? 0 : ms;
  final totalSec = clamped ~/ 1000;
  final h = totalSec ~/ 3600;
  final m = (totalSec % 3600) ~/ 60;
  final s = totalSec % 60;
  final tenths = (clamped % 1000) ~/ 100;
  final hh = h.toString().padLeft(2, '0');
  final mm = m.toString().padLeft(2, '0');
  final ss = s.toString().padLeft(2, '0');
  if (h > 0) {
    return showTenths ? '$hh:$mm:$ss.$tenths' : '$hh:$mm:$ss';
  }
  return showTenths ? '$mm:$ss.$tenths' : '$mm:$ss';
}

String formatSrtTime(int ms) {
  final clamped = ms < 0 ? 0 : ms;
  final totalSec = clamped ~/ 1000;
  final h = (totalSec ~/ 3600).toString().padLeft(2, '0');
  final m = ((totalSec % 3600) ~/ 60).toString().padLeft(2, '0');
  final s = (totalSec % 60).toString().padLeft(2, '0');
  final millis = (clamped % 1000).toString().padLeft(3, '0');
  return '$h:$m:$s,$millis';
}

String formatVttTime(int ms) => formatSrtTime(ms).replaceAll(',', '.');
