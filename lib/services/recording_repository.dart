import 'dart:io';

import '../models/recording.dart';
import 'offline_summarizer.dart';

/// Persists recordings, bookmarks with notes, transcripts, and summaries locally
/// as JSON inside the app's private Android storage directory.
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
    const lectureSegments = <TranscriptSegment>[
      TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 32000,
        endMs: 56000,
        text:
            'أهلاً بكم جميعاً في محاضرة هندسة الذكاء الاصطناعي المحلي على هواتف أندرويد. اليوم نراجع خطة تسجيل محاضرات مدتها ثلاث ساعات كاملة دون إنترنت وبأقل استهلاك للبطارية.',
      ),
      TranscriptSegment(
        speakerId: 2,
        speakerName: 'المتحدث 2',
        startMs: 62000,
        endMs: 84000,
        text:
            'ما هي أفضل صيغة صوتية لتخزين تسجيل مدته ثلاث ساعات مع الحفاظ على وضوح الكلام لمحركات تحويل الصوت إلى نص؟',
      ),
      TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 85000,
        endMs: 118000,
        text:
            'ننصح باعتماد صيغة AAC-LC أحادية القناة بتردد 16 كيلوهرتز ومعدل بت 48 كيلوبت لأن حجم ثلاث ساعات لا يتجاوز 65 ميجابايت فقط. كما يجب تشغيل خدمة خلفية مع WakeLock عند قفل الشاشة.',
      ),
      TranscriptSegment(
        speakerId: 2,
        speakerName: 'المتحدث 2',
        startMs: 132000,
        endMs: 158000,
        text:
            'وكيف نحقق سرعة البرق في نسخ ملف ثلاث ساعات محلياً بدون خوادم خارجية؟',
      ),
      TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 162000,
        endMs: 205000,
        text:
            'أوصى الفريق بدمج كاشف الصمت VAD لتخطي الفراغات وتقليل المعالجة بنحو 37 بالمئة، ثم معالجة الشرائح عبر محرك Whisper Q5_1 بتعليمات ARM64 NEON.',
      ),
      TranscriptSegment(
        speakerId: 3,
        speakerName: 'المتحدث 3',
        startMs: 240000,
        endMs: 278000,
        text:
            'وبالنسبة للتلخيص، تقرر دمج محرك TextRank العربي المجاني ليعمل فوراً في أقل من ثانية واحدة دون إنترنت، مع اجتماع مراجعة يوم الخميس القادم.',
      ),
    ];

    const travelSegments = <TranscriptSegment>[
      TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 32000,
        endMs: 52000,
        text: 'يجب أن نبدأ التخطيط لرحلتنا القادمة الآن وتحديد موعد الإجازة النهائي.',
      ),
      TranscriptSegment(
        speakerId: 2,
        speakerName: 'المتحدث 2',
        startMs: 62000,
        endMs: 80000,
        text: 'تحققت من الرحلات الجوية والأسعار مناسبة جداً هذا الشهر مقارنة بالشهر القادم.',
      ),
      TranscriptSegment(
        speakerId: 1,
        speakerName: 'المتحدث 1',
        startMs: 84000,
        endMs: 108000,
        text: 'ممتاز! اتفقنا على حجز تذاكر ذهاب وعودة واختيار الرحلة الصباحية الساعة التاسعة.',
      ),
      TranscriptSegment(
        speakerId: 2,
        speakerName: 'المتحدث 2',
        startMs: 112000,
        endMs: 136000,
        text: 'فكرة رائعة. ماذا عن السكن واستئجار سيارة بكوبون خصم لتوفير الميزانية؟',
      ),
    ];

    final lectureText = lectureSegments.map((s) => s.text).join(' ');
    final travelText = travelSegments.map((s) => s.text).join(' ');

    return [
      RecordingItem(
        id: 'seed-lecture-3h',
        title: 'محاضرة الذكاء الاصطناعي المحلي',
        groupLabel: 'اليوم',
        dateLabel: 'اليوم 1:36 م',
        filePath: null,
        durationMs: 10_694_000, // 02:58:14 (~3 hours)
        sizeBytes: 67_300_000,
        mode: RecordingMode.standard,
        bookmarksMs: const [38000, 85000, 162000],
        bookmarks: const [
          BookmarkEntry(
            timeMs: 38000,
            quote: 'اليوم نراجع خطة تسجيل محاضرات ثلاث ساعات بدون إنترنت...',
            note: '',
          ),
          BookmarkEntry(
            timeMs: 85000,
            quote: 'اعتماد صيغة AAC-LC أحادية القناة 16 كيلوهرتز...',
            note: 'مراجعة إعدادات الجودة وحجم الـ 65MB قبل الإطلاق',
          ),
          BookmarkEntry(
            timeMs: 162000,
            quote: 'دمج كاشف الصمت VAD لتقليل المعالجة بنسبة 37%...',
            note: '',
          ),
        ],
        segments: lectureSegments,
        summary: OfflineSummarizer.summarize(
          lectureText,
          segments: lectureSegments,
          maxBullets: 5,
        ),
        isTranscribed: true,
        speedLabel: '14.2x',
        isDemoData: true,
      ),
      RecordingItem(
        id: 'seed-travel',
        title: 'مقابلة خطة السفر والميزانية',
        groupLabel: 'اليوم',
        dateLabel: 'اليوم 8:34 ص',
        filePath: null,
        durationMs: 730_000, // 12:10
        sizeBytes: 4_350_000,
        mode: RecordingMode.interview,
        bookmarksMs: const [32000, 84000],
        bookmarks: const [
          BookmarkEntry(
            timeMs: 32000,
            quote: 'يجب أن نبدأ التخطيط لرحلتنا القادمة الآن...',
            note: '',
          ),
          BookmarkEntry(
            timeMs: 84000,
            quote: 'حجز تذاكر ذهاب وعودة الساعة التاسعة صباحاً...',
            note: 'اختيار مقعد بجانب النافذة على رحلة الساعة 9 صباحاً',
          ),
        ],
        segments: travelSegments,
        summary: OfflineSummarizer.summarize(
          travelText,
          segments: travelSegments,
          maxBullets: 4,
        ),
        isTranscribed: true,
        speedLabel: '18.5x',
        isDemoData: true,
      ),
      RecordingItem(
        id: 'seed-recipe',
        title: 'ملاحظات سريعة — قائمة التسوق',
        groupLabel: 'هذا الأسبوع',
        dateLabel: '14 يونيو 1:36 م',
        filePath: null,
        durationMs: 186_000, // 3:06
        sizeBytes: 1_120_000,
        mode: RecordingMode.speechToText,
        segments: const [
          TranscriptSegment(
            speakerId: 1,
            speakerName: 'المتحدث 1',
            startMs: 0,
            endMs: 38000,
            text:
                'خبز، حليب، بيض، زيت زيتون بكر، طماطم طازجة، ريحان، خضروات، ومعكرونة سباغيتي.',
          ),
        ],
        isTranscribed: true,
        speedLabel: '22.0x',
        isDemoData: true,
      ),
    ];
  }
}
