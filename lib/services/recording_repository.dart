import 'dart:io';

import '../models/recording.dart';
import 'offline_summarizer.dart';

/// Persists recordings, bookmarks, transcripts, and summaries locally as JSON
/// inside the app's private Android storage directory (zero network dependency).
class RecordingRepository {
  final String? storageDir;

  RecordingRepository({this.storageDir});

  File? get _indexFile =>
      storageDir == null ? null : File('$storageDir/recordings_index.json');

  Future<List<RecordingItem>> loadAll() async {
    try {
      final file = _indexFile;
      if (file != null && await file.exists()) {
        final raw = await file.readAsString();
        if (raw.trim().isNotEmpty) {
          return RecordingItem.decodeList(raw);
        }
      }
    } catch (_) {
      // Fallback to seed data if storage is unreadable.
    }
    return buildSeedRecordings();
  }

  Future<void> saveAll(List<RecordingItem> items) async {
    try {
      final file = _indexFile;
      if (file == null) return;
      await file.parent.create(recursive: true);
      await file.writeAsString(RecordingItem.encodeList(items));
    } catch (_) {}
  }

  static List<RecordingItem> buildSeedRecordings() {
    final lectureSegments = <TranscriptSegment>[
      const TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 0,
        endMs: 18000,
        text:
            'أهلاً بكم جميعاً في محاضرة هندسة الذكاء الاصطناعي المحلي على هواتف أندرويد. اليوم نراجع خطة تسجيل محاضرات مدتها ثلاث ساعات كاملة دون الحاجة للاتصال بالإنترنت وبأقل استهلاك للبطارية.',
      ),
      const TranscriptSegment(
        speakerId: 2,
        speakerName: 'المتحدث 2',
        startMs: 420000,
        endMs: 441000,
        text:
            'ما هي أفضل صيغة صوتية لتخزين تسجيل مدته ثلاث ساعات مع الحفاظ على وضوح الكلام لمحركات تحويل الصوت إلى نص؟',
      ),
      const TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 442000,
        endMs: 472000,
        text:
            'ننصح باعتماد صيغة AAC-LC أحادية القناة بتردد 16 كيلوهرتز ومعدل بت 48 كيلوبت في الثانية لأن حجم ثلاث ساعات لا يتجاوز 65 ميجابايت فقط. كما يجب تشغيل خدمة خلفية مع WakeLock لضمان استمرار التسجيل عند قفل الشاشة.',
      ),
      const TranscriptSegment(
        speakerId: 3,
        speakerName: 'المتحدث 3',
        startMs: 2810000,
        endMs: 2834000,
        text:
            'وكيف نحقق سرعة فائقة في نسخ ملف ثلاث ساعات محلياً بدون خوادم خارجية؟',
      ),
      const TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 2835000,
        endMs: 2870000,
        text:
            'أوصى الفريق بدمج كاشف الصمت Silero VAD لتخطي الفراغات الصوتية وتقليل مدة المعالجة بنحو 35 بالمئة، ثم تقسيم الصوت إلى مقاطع مدة كل منها 25 ثانية ومعالجتها على محرك Whisper Q5_1 أو Sherpa-ONNX INT8 بتعليمات ARM64 NEON.',
      ),
      const TranscriptSegment(
        speakerId: 2,
        speakerName: 'المتحدث 2',
        startMs: 6120000,
        endMs: 6148000,
        text:
            'وبالنسبة للتلخيص، تقرر دمج محرك TextRank العربي المجاني داخل التطبيق ليعمل في أقل من ثانية واحدة وبدون تحميل ملفات إضافية، مع دعم نموذج Qwen2.5-1.5B الاختياري عبر llama.cpp لتلخيص Map-Reduce العميق.',
      ),
    ];

    final lectureText = lectureSegments.map((s) => s.text).join(' ');

    return [
      RecordingItem(
        id: 'seed-lecture-3h',
        title: 'محاضرة هندسة الذكاء الاصطناعي المحلي',
        groupLabel: 'اليوم',
        dateLabel: '16 يونيو 2026 • 14:20',
        filePath: null,
        durationMs: 10_694_000, // 02:58:14 (~3 hours)
        sizeBytes: 67_300_000,
        mode: RecordingMode.interview,
        bookmarksMs: const [420000, 2810000, 6120000],
        segments: lectureSegments,
        summary: OfflineSummarizer.summarize(lectureText, maxBullets: 3),
        isTranscribed: true,
        speedLabel: '14.2x',
        isDemoData: true,
      ),
      const RecordingItem(
        id: 'seed-travel',
        title: 'مقابلة خطة السفر والميزانية',
        groupLabel: 'اليوم',
        dateLabel: '16 يونيو 2026 • 10:02',
        filePath: null,
        durationMs: 158_000,
        sizeBytes: 1_150_000,
        mode: RecordingMode.interview,
        bookmarksMs: [38000, 102000],
        segments: [
          TranscriptSegment(
            speakerId: 1,
            speakerName: 'المتحدث 1',
            startMs: 3000,
            endMs: 19000,
            text:
                'نحتاج أن نبدأ التخطيط لرحلتنا القادمة الآن وتحديد موعد الإجازة النهائي.',
          ),
          TranscriptSegment(
            speakerId: 2,
            speakerName: 'المتحدث 2',
            startMs: 21000,
            endMs: 36000,
            text:
                'تحققت من الرحلات الجوية والأسعار ممتازة ومناسبة هذا الشهر مقارنة بالشهر القادم.',
          ),
          TranscriptSegment(
            speakerId: 1,
            speakerName: 'المتحدث 1',
            startMs: 38000,
            endMs: 58000,
            text:
                'ممتاز! اتفقنا على حجز تذاكر ذهاب وعودة واختيار الرحلة الصباحية الساعة الثامنة.',
          ),
          TranscriptSegment(
            speakerId: 2,
            speakerName: 'المتحدث 2',
            startMs: 102000,
            endMs: 128000,
            text:
                'يجب أيضاً حجز سكن قريب من وسط المدينة لتقليل تكاليف المواصلات اليومية.',
          ),
        ],
        isTranscribed: true,
        speedLabel: '18.5x',
        isDemoData: true,
      ),
      const RecordingItem(
        id: 'seed-recipe',
        title: 'وصفة تحضير المعكرونة بالصلصة',
        groupLabel: 'هذا الأسبوع',
        dateLabel: '14 يونيو 2026 • 19:45',
        filePath: null,
        durationMs: 84_000,
        sizeBytes: 620_000,
        mode: RecordingMode.standard,
        segments: [
          TranscriptSegment(
            speakerId: 1,
            speakerName: 'المتحدث 1',
            startMs: 0,
            endMs: 32000,
            text:
                'المكونات المطلوبة: أربع حبات طماطم طازجة، فصان من الثوم، زيت زيتون بكر، ريحان طازج، ومعكرونة سباغيتي.',
          ),
        ],
        isTranscribed: true,
        speedLabel: '22.0x',
        isDemoData: true,
      ),
    ];
  }
}
