import 'dart:isolate';
import 'dart:math';

import '../models/recording.dart';

/// Zero-dependency, 100% offline Arabic & English extractive summarizer
/// using TF-IDF cosine similarity + TextRank (PageRank) + cue-phrase boosting.
///
/// Generates Samsung Galaxy AI-style structured output:
/// - Topic keyword chips
/// - Timestamped summary sections with concise bullet points
/// - Actionable Reminder / Calendar Event suggestions
///
/// For 3-hour transcripts (20,000–40,000 words), automatically uses hierarchical
/// chunk-then-merge summarization inside a background [Isolate].
class OfflineSummarizer {
  static const int maxSinglePassSentences = 120;
  static const int chunkSizeSentences = 60;

  static const Set<String> _stopwords = {
    'في', 'من', 'الي', 'على', 'عن', 'مع', 'هذا', 'هذه', 'ذلك', 'تلك',
    'الذي', 'التي', 'الذين', 'كما', 'ان', 'كان', 'كانت', 'يكون', 'تكون',
    'هو', 'هي', 'هم', 'نحن', 'انا', 'انت', 'قد', 'لقد', 'لم', 'لن', 'لا',
    'ما', 'ماذا', 'هل', 'او', 'ثم', 'لكن', 'بل', 'بين', 'عند', 'بعد', 'قبل',
    'حتى', 'خلال', 'حول', 'دون', 'غير', 'كل', 'بعض', 'جميع', 'جدا', 'ايضا',
    'فقط', 'نحو', 'فيها', 'منها', 'عليه', 'عليها', 'لذلك', 'بذلك', 'اذ', 'اذا',
    'وهو', 'وهي', 'وفي', 'ومن', 'ولا', 'والتي', 'والذي', 'الان', 'مثل', 'تحت',
    'فوق', 'بها', 'لها', 'لهم', 'منهم', 'فيما', 'اكثر', 'اقل',
    'the', 'a', 'an', 'is', 'are', 'was', 'were', 'be', 'been', 'being',
    'have', 'has', 'had', 'do', 'does', 'did', 'will', 'would', 'should',
    'could', 'in', 'on', 'at', 'to', 'for', 'of', 'with', 'by', 'from', 'as',
    'and', 'or', 'but', 'if', 'then', 'than', 'that', 'this', 'these', 'those',
    'it', 'its',
  };

  static final RegExp _tashkeelRegex = RegExp(r'[\u0617-\u061A\u064B-\u0652]');
  static final RegExp _nonWordRegex =
      RegExp(r'[^\u0621-\u064A0-9a-zA-Z\s]');
  static final RegExp _sentenceSplitRegex = RegExp(r'(?<=[.!?؟])\s+|\n+');
  static final RegExp _cuePhraseRegex = RegExp(
    r'(يجب|تقرر|اتفقنا|الخلاصه|المهم|ننصح|اوصي|الختام|الهدف|مهمه|تكليف|must|decided|summary|important|action|recommend)',
  );
  static final RegExp _actionRegex = RegExp(
    r'(يجب|تقرر|تكليف|اتفقنا|مراجعه|اختبار|اعداد|دمج|حفظ|حجز|الخميس|القادم|اجتماع|رحله|موعد|action|todo|follow.?up|deadline|book|flight|rental|trip|meeting)',
  );
  static final RegExp _eventCueRegex = RegExp(
    r'(الخميس|الجمعه|الاحد|الاثنين|الثلاثاء|الاربعاء|السبت|موعد|اجتماع|رحله|محاضره|سفر|القادم|trip|flight|meeting|event|hotel)',
  );

  static String normalizeArabic(String text) {
    return text
        .replaceAll(_tashkeelRegex, '')
        .replaceAll(RegExp(r'[إأآا]'), 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll('ة', 'ه')
        .replaceAll('ؤ', 'و')
        .replaceAll('ئ', 'ي')
        .replaceAll(_nonWordRegex, ' ')
        .toLowerCase();
  }

  static Future<SummaryResult> summarizeAsync(
    String rawText, {
    List<TranscriptSegment>? segments,
    int maxBullets = 6,
    int maxKeywords = 6,
  }) {
    final segData = segments
        ?.map((s) => (startMs: s.startMs, text: s.text))
        .toList();
    return Isolate.run(
      () => _summarizeWithPairs(
        rawText,
        segPairs: segData,
        maxBullets: maxBullets,
        maxKeywords: maxKeywords,
      ),
    );
  }

  static SummaryResult summarize(
    String rawText, {
    List<TranscriptSegment>? segments,
    int maxBullets = 6,
    int maxKeywords = 6,
  }) {
    final segData = segments
        ?.map((s) => (startMs: s.startMs, text: s.text))
        .toList();
    return _summarizeWithPairs(
      rawText,
      segPairs: segData,
      maxBullets: maxBullets,
      maxKeywords: maxKeywords,
    );
  }

  static SummaryResult _summarizeWithPairs(
    String rawText, {
    List<({int startMs, String text})>? segPairs,
    int maxBullets = 6,
    int maxKeywords = 6,
  }) {
    final sw = Stopwatch()..start();
    final cleaned = rawText.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (cleaned.isEmpty) {
      return const SummaryResult(
        executiveBullets: [],
        sections: [],
        actionItems: [],
        keywords: [],
        suggestions: [],
        originalWords: 0,
        summaryWords: 0,
        compressionPercent: 0,
        elapsedMs: 0,
      );
    }

    final originalWords = cleaned.split(' ').where((w) => w.isNotEmpty).length;
    final allSentences = _splitSentences(cleaned);
    final keywords = _extractKeywords(cleaned, limit: maxKeywords);
    final actions = _extractActionItems(allSentences, limit: 4);
    final suggestions = _extractSuggestions(actions, keywords);

    final List<String> bullets;
    if (allSentences.length <= maxBullets) {
      bullets = allSentences;
    } else if (allSentences.length > maxSinglePassSentences) {
      final reduced = <String>[];
      for (var i = 0; i < allSentences.length; i += chunkSizeSentences) {
        final end = min(allSentences.length, i + chunkSizeSentences);
        final chunk = allSentences.sublist(i, end);
        reduced.addAll(_rankSentences(chunk, topK: 4));
      }
      bullets = _rankSentences(reduced, topK: maxBullets);
    } else {
      bullets = _rankSentences(allSentences, topK: maxBullets);
    }

    final sections = _buildTimestampedSections(
      segPairs: segPairs,
      fallbackBullets: bullets,
      keywords: keywords,
    );

    final summaryWords =
        bullets.join(' ').split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
    final compression =
        ((1 - (summaryWords / max(1, originalWords))) * 100).round().clamp(0, 99);

    sw.stop();
    return SummaryResult(
      executiveBullets: bullets,
      sections: sections,
      actionItems: actions,
      keywords: keywords,
      suggestions: suggestions,
      originalWords: originalWords,
      summaryWords: summaryWords,
      compressionPercent: compression,
      elapsedMs: sw.elapsedMicroseconds / 1000.0,
    );
  }

  static List<SummarySection> _buildTimestampedSections({
    required List<({int startMs, String text})>? segPairs,
    required List<String> fallbackBullets,
    required List<String> keywords,
  }) {
    if (segPairs != null && segPairs.length >= 2) {
      final groupCount = segPairs.length >= 4 ? 2 : 1;
      final chunkSize = (segPairs.length / groupCount).ceil();
      final out = <SummarySection>[];
      for (var g = 0; g < segPairs.length; g += chunkSize) {
        final end = min(segPairs.length, g + chunkSize);
        final slice = segPairs.sublist(g, end);
        final combined = slice.map((e) => e.text).join(' ');
        final sents = _splitSentences(combined);
        final top = sents.length <= 3 ? sents : _rankSentences(sents, topK: 3);
        final localKeys = _extractKeywords(combined, limit: 2);
        final title = localKeys.isNotEmpty
            ? 'محور: ${localKeys.join(' و')}'
            : (keywords.isNotEmpty ? keywords.first : 'ملخص المقطع');
        out.add(
          SummarySection(
            title: title,
            startMs: slice.first.startMs,
            bullets: top,
          ),
        );
      }
      return out;
    }

    if (fallbackBullets.isEmpty) return const [];
    final title = keywords.isNotEmpty ? keywords.take(2).join(' · ') : 'الملخص';
    return [
      SummarySection(
        title: title,
        startMs: segPairs?.isNotEmpty == true ? segPairs!.first.startMs : 0,
        bullets: fallbackBullets.take(4).toList(),
      ),
    ];
  }

  static List<SummarySuggestion> _extractSuggestions(
    List<String> actions,
    List<String> keywords,
  ) {
    final out = <SummarySuggestion>[];
    if (actions.isNotEmpty) {
      final short = actions.first.split(' ').take(5).join(' ');
      out.add(SummarySuggestion(type: 'reminder', label: 'تذكير: $short'));
    }
    final eventHit = actions.firstWhere(
      (a) => _eventCueRegex.hasMatch(normalizeArabic(a)),
      orElse: () => '',
    );
    if (eventHit.isNotEmpty) {
      final short = eventHit.split(' ').take(4).join(' ');
      out.add(SummarySuggestion(type: 'event', label: 'حدث: $short'));
    } else if (keywords.isNotEmpty) {
      out.add(SummarySuggestion(type: 'event', label: 'حدث: ${keywords.first}'));
    }
    return out;
  }

  static List<String> _splitSentences(String text) {
    final parts = text
        .split(_sentenceSplitRegex)
        .map((s) => s.trim())
        .where((s) => s.length >= 16)
        .toList();
    if (parts.isNotEmpty) return parts;
    final words = text.split(' ').where((w) => w.isNotEmpty).toList();
    final grouped = <String>[];
    for (var i = 0; i < words.length; i += 22) {
      final end = min(words.length, i + 22);
      grouped.add(words.sublist(i, end).join(' '));
    }
    return grouped;
  }

  static List<String> _rankSentences(List<String> sentences, {required int topK}) {
    final n = sentences.length;
    if (n <= topK) return sentences;

    final tokens = sentences
        .map(
          (s) => normalizeArabic(s)
              .split(RegExp(r'\s+'))
              .where((w) => w.length > 2 && !_stopwords.contains(w))
              .toList(),
        )
        .toList();

    final df = <String, int>{};
    for (final toks in tokens) {
      for (final w in toks.toSet()) {
        df[w] = (df[w] ?? 0) + 1;
      }
    }

    final tfidf = <Map<String, double>>[];
    final norms = <double>[];
    for (final toks in tokens) {
      final vec = <String, double>{};
      final len = toks.isEmpty ? 1.0 : toks.length.toDouble();
      for (final w in toks) {
        vec[w] = (vec[w] ?? 0) + (1.0 / len);
      }
      var sumSq = 0.0;
      for (final entry in vec.entries.toList()) {
        final idf = log((n + 1.0) / ((df[entry.key] ?? 1) + 0.5)) + 1.0;
        final val = entry.value * idf;
        vec[entry.key] = val;
        sumSq += val * val;
      }
      tfidf.add(vec);
      norms.add(sqrt(sumSq));
    }

    final weights = List.generate(n, (_) => List<double>.filled(n, 0.0));
    final rowSums = List<double>.filled(n, 0.0);
    for (var i = 0; i < n; i++) {
      final ni = norms[i];
      if (ni == 0) continue;
      final vi = tfidf[i];
      for (var j = i + 1; j < n; j++) {
        final nj = norms[j];
        if (nj == 0) continue;
        final vj = tfidf[j];
        final small = vi.length <= vj.length ? vi : vj;
        final large = vi.length <= vj.length ? vj : vi;
        var dot = 0.0;
        small.forEach((k, v) {
          final other = large[k];
          if (other != null) dot += v * other;
        });
        if (dot > 0) {
          final sim = dot / (ni * nj);
          weights[i][j] = sim;
          weights[j][i] = sim;
          rowSums[i] += sim;
          rowSums[j] += sim;
        }
      }
    }

    const damping = 0.85;
    var scores = List<double>.filled(n, 1.0 / n);
    for (var iter = 0; iter < 12; iter++) {
      final next = List<double>.filled(n, (1.0 - damping) / n);
      for (var i = 0; i < n; i++) {
        final denom = rowSums[i];
        if (denom == 0) continue;
        final share = damping * (scores[i] / denom);
        for (var j = 0; j < n; j++) {
          final w = weights[i][j];
          if (w > 0) next[j] += share * w;
        }
      }
      scores = next;
    }

    final ranked = List.generate(n, (i) {
      final normSent = normalizeArabic(sentences[i]);
      var bonus = 1.0;
      if (i == 0) bonus += 0.14;
      if (i == n - 1) bonus += 0.08;
      if (_cuePhraseRegex.hasMatch(normSent)) bonus += 0.18;
      if (RegExp(r'\d').hasMatch(sentences[i])) bonus += 0.07;
      return (idx: i, score: scores[i] * bonus, text: sentences[i]);
    });

    ranked.sort((a, b) => b.score.compareTo(a.score));
    final selected = ranked.take(topK).toList()
      ..sort((a, b) => a.idx.compareTo(b.idx));
    return selected.map((e) => e.text).toList();
  }

  static List<String> _extractKeywords(String text, {int limit = 6}) {
    final freq = <String, int>{};
    final display = <String, String>{};
    for (final raw in text.split(RegExp(r'\s+'))) {
      final clean = raw.replaceAll(RegExp(r'[^\u0621-\u064A0-9a-zA-Z-]'), '');
      final norm = normalizeArabic(clean).trim();
      if (norm.length <= 3 || _stopwords.contains(norm)) continue;
      if (RegExp(r'^\d+$').hasMatch(norm)) continue;
      freq[norm] = (freq[norm] ?? 0) + 1;
      display.putIfAbsent(norm, () => clean);
    }
    final entries = freq.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    return entries.take(limit).map((e) => display[e.key] ?? e.key).toList();
  }

  static List<String> _extractActionItems(List<String> sentences, {int limit = 4}) {
    final found = <String>[];
    for (final s in sentences) {
      if (_actionRegex.hasMatch(normalizeArabic(s))) {
        found.add(s);
        if (found.length >= limit) break;
      }
    }
    return found;
  }
}
