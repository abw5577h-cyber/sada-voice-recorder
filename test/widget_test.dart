import 'package:flutter_test/flutter_test.dart';
import 'package:sada_recorder/models/recording.dart';
import 'package:sada_recorder/services/model_manager.dart';
import 'package:sada_recorder/services/offline_summarizer.dart';
import 'package:sada_recorder/services/offline_transcriber.dart';

void main() {
  group('OfflineSummarizer', () {
    test('normalizes Arabic diacritics and letter variants', () {
      const raw = 'إدارةُ الأَنْظِمَةِ الذَّكِيَّةِ على مَدَى ثلاثِ ساعاتٍ';
      final norm = OfflineSummarizer.normalizeArabic(raw);
      expect(norm.contains('اداره'), isTrue);
      expect(norm.contains('الانظمه'), isTrue);
      expect(norm.contains('علي'), isTrue);
    });

    test('summarizes Arabic lecture text with bullets, actions, and keywords', () {
      const text =
          'أهلاً بكم جميعاً في محاضرة تحسين أداء التطبيقات المحلية على أندرويد دون إنترنت. '
          'يجب اعتماد صيغة AAC-LC بمعدل 48 كيلوبت في الثانية لأن حجم تسجيل ثلاث ساعات لا يتجاوز 65 ميجابايت فقط. '
          'أوصى الفريق الهندسي بدمج كاشف الصمت Silero VAD لتخطي الفراغات الصوتية وتقليل وقت المعالجة بنسبة 35 بالمئة. '
          'تقرر تكليف أحمد بتصميم واجهة التسجيل الفاتحة والداكنة وتكليف سارة باختبار دقة اللهجات العربية يوم الخميس القادم. '
          'يمكن أيضاً تشغيل محرك TextRank العربي المدمج لتوليد ملخص فوري في أقل من ثانية واحدة دون أي اتصال بالإنترنت.';

      final res = OfflineSummarizer.summarize(text, maxBullets: 3);
      expect(res.executiveBullets, isNotEmpty);
      expect(res.executiveBullets.length, lessThanOrEqualTo(3));
      expect(res.keywords, isNotEmpty);
      expect(res.actionItems, isNotEmpty);
      expect(res.compressionPercent, greaterThan(0));
    });

    test('handles 3-hour scale transcript (~30,000 words) via hierarchical mode quickly', () {
      const baseParagraph =
          'يجب تفعيل كاشف الصمت Silero VAD لتسريع نسخ المحاضرات الطويلة التي تصل إلى ثلاث ساعات كاملة. '
          'تقرر استخدام نموذج Whisper Q5_1 أو Sherpa-ONNX INT8 على معالج الهاتف بدون إنترنت وبسرعة فائقة. '
          'كما يتم حفظ كل شريحة نصية فوراً داخل قاعدة بيانات محلية لضمان عدم فقدان أي بيانات عند إطفاء الشاشة. ';
      // ~46 words per repeat -> 660 repeats ≈ 30,360 words (~3 hours of Arabic speech!)
      final threeHourTranscript = List.filled(660, baseParagraph).join(' ');

      final sw = Stopwatch()..start();
      final res = OfflineSummarizer.summarize(threeHourTranscript, maxBullets: 4);
      sw.stop();

      expect(res.originalWords, greaterThan(25000));
      expect(res.executiveBullets.length, equals(4));
      expect(res.keywords, isNotEmpty);
      expect(sw.elapsedMilliseconds, lessThan(5000));
    });
  });

  group('VadChunkPlanner & TurboBatchScheduler', () {
    test('plans exact 3-hour (10,800s) overlapping chunks', () {
      final chunks = VadChunkPlanner.plan(
        totalDurationMs: 10_800_000,
        chunkWindowMs: 25_000,
        overlapMs: 1_000,
      );
      expect(chunks.length, equals(450));
      expect(chunks.first.startMs, equals(0));
      expect(chunks.last.endMs, equals(10_800_000));
    });

    test('runs chunks in parallel and returns sorted segments', () async {
      final chunks = VadChunkPlanner.plan(totalDurationMs: 120_000);
      final segs = await TurboBatchScheduler.runParallel(
        chunks: chunks,
        concurrency: 4,
        worker: (c) async {
          await Future<void>.delayed(Duration(milliseconds: (c.index % 3) * 5));
          return [
            TranscriptSegment(
              speakerId: 1,
              speakerName: 'المتحدث 1',
              startMs: c.startMs,
              endMs: c.endMs,
              text: 'شريحة ${c.index}',
            ),
          ];
        },
      );
      expect(segs.length, equals(chunks.length));
      for (var i = 1; i < segs.length; i++) {
        expect(segs[i].startMs, greaterThanOrEqualTo(segs[i - 1].startMs));
      }
    });

    test('formats SRT and VTT exports properly', () {
      const segs = [
        TranscriptSegment(
          speakerId: 1,
          speakerName: 'المتحدث 1',
          startMs: 3000,
          endMs: 12500,
          text: 'اختبار التصدير',
        ),
      ];
      final srt = OfflineTranscriptionPipeline.exportSrt(segs);
      final vtt = OfflineTranscriptionPipeline.exportVtt(segs);
      expect(srt, contains('00:00:03,000 --> 00:00:12,500'));
      expect(vtt, startsWith('WEBVTT'));
      expect(vtt, contains('00:00:03.000 --> 00:00:12.500'));
    });

    test('estimates 3-hour AAC storage cleanly (~64.8 MB)', () {
      final mb = ModelManager.estimateAudioMb(180);
      expect(mb, closeTo(64.8, 0.2));
    });
  });
}
