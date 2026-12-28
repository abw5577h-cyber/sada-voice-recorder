import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/model_manager.dart';
import '../services/native_audio_bridge.dart';
import '../services/offline_summarizer.dart';
import '../services/offline_transcriber.dart';

class SummaryScreen extends StatefulWidget {
  final RecordingItem recording;
  final NativeAudioBridge bridge;
  final WhisperEngineStatus engineStatus;
  final String activeModelId;
  final void Function(RecordingItem updated) onRecordingUpdated;
  final VoidCallback onOpenModels;

  const SummaryScreen({
    super.key,
    required this.recording,
    required this.bridge,
    required this.engineStatus,
    required this.activeModelId,
    required this.onRecordingUpdated,
    required this.onOpenModels,
  });

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  final OfflineTranscriptionPipeline _pipeline = OfflineTranscriptionPipeline();
  StreamSubscription<TranscriptionProgress>? _jobSub;
  StreamSubscription<NativeWhisperEvent>? _nativeSub;

  bool _isSummarizing = false;
  bool _isTranscribing = false;
  String _selectedLanguage = 'ar';
  String? _statusMessage;
  double _progressFraction = 0.0;
  double _silenceRemovedPct = 0.0;
  double _lastSpeed = 0.0;
  SummaryResult? _summary;

  @override
  void initState() {
    super.initState();
    _summary = widget.recording.summary;
    if (_summary == null && widget.recording.segments.isNotEmpty) {
      _runOfflineSummary();
    }
    _nativeSub = widget.bridge.whisperEventStream.listen(_handleNativeEvent);
  }

  @override
  void didUpdateWidget(covariant SummaryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recording.id != widget.recording.id) {
      _summary = widget.recording.summary;
      _statusMessage = null;
      _progressFraction = 0.0;
      if (_summary == null && widget.recording.segments.isNotEmpty) {
        _runOfflineSummary();
      }
    }
  }

  void _handleNativeEvent(NativeWhisperEvent ev) {
    if (!mounted) return;
    if (ev.isError) {
      setState(() {
        _isTranscribing = false;
        _statusMessage = ev.errorMessage;
      });
      return;
    }

    setState(() {
      _progressFraction = ev.isCompleted ? 1.0 : ev.fraction;
      _silenceRemovedPct = ev.silenceRemovedPct;
      _lastSpeed = ev.speedMultiplier;
      _statusMessage = ev.isCompleted
          ? 'اكتمل النسخ المحلي (${ev.processedChunks} شريحة • ${ev.speedMultiplier.toStringAsFixed(1)}x)'
          : 'نسخ الشريحة ${ev.processedChunks} عبر whisper.cpp • إزالة صمت ${ev.silenceRemovedPct.toStringAsFixed(0)}%';
      if (ev.isCompleted) {
        _isTranscribing = false;
      }
    });

    if (ev.segments.isNotEmpty) {
      final updated = widget.recording.copyWith(
        segments: ev.segments,
        isTranscribed: ev.isCompleted,
        speedLabel: '${ev.speedMultiplier.toStringAsFixed(1)}x',
      );
      widget.onRecordingUpdated(updated);
      if (ev.isCompleted) {
        _runOfflineSummaryForText(updated);
      }
    }
  }

  Future<void> _runOfflineSummary() async {
    await _runOfflineSummaryForText(widget.recording);
  }

  Future<void> _runOfflineSummaryForText(RecordingItem rec) async {
    final text = rec.fullTranscriptText;
    if (text.trim().isEmpty) return;
    setState(() => _isSummarizing = true);
    final res = await OfflineSummarizer.summarizeAsync(text, maxBullets: 4);
    if (!mounted) return;
    setState(() {
      _summary = res;
      _isSummarizing = false;
    });
    widget.onRecordingUpdated(rec.copyWith(summary: res));
  }

  Future<void> _startLightningTranscription() async {
    if (_isTranscribing) return;

    final filePath = widget.recording.filePath;
    final canUseNative = widget.engineStatus.isReadyToTranscribe &&
        filePath != null &&
        filePath.isNotEmpty;

    if (canUseNative) {
      setState(() {
        _isTranscribing = true;
        _progressFraction = 0.02;
        _statusMessage = 'جارٍ فك ترميز الصوت وتقليم الصمت عبر C++ VAD...';
      });
      final started = await widget.bridge.transcribeFileNative(
        audioPath: filePath,
        language: _selectedLanguage,
      );
      if (!started && mounted) {
        setState(() {
          _isTranscribing = false;
          _statusMessage = 'تعذّر بدء المحرك المحلي — تأكد من استيراد نموذج .bin.';
        });
      }
      return;
    }

    // Honest fallback preview when running on a demo item or before importing a .bin model.
    final model = ModelManager.byId(widget.activeModelId);
    setState(() {
      _isTranscribing = true;
      _progressFraction = 0.0;
      _statusMessage = widget.engineStatus.whisperCompiled && filePath != null
          ? 'لم يتم استيراد ملف .bin بعد — عرض معاينة تقسيم الشرائح'
          : 'معاينة خطة التقسيم (Silero VAD) لتسجيل ${formatMs(widget.recording.durationMs)}';
    });

    _jobSub?.cancel();
    _jobSub = _pipeline
        .runChunkedJob(recording: widget.recording, model: model)
        .listen((p) {
      if (!mounted) return;
      setState(() {
        _progressFraction = p.fraction;
        _lastSpeed = p.speedMultiplier;
        _statusMessage = p.stageLabel;
        if (p.isCompleted) _isTranscribing = false;
      });
      if (p.isCompleted && widget.recording.segments.isEmpty) {
        widget.onRecordingUpdated(
          widget.recording.copyWith(
            segments: p.partialSegments,
            isTranscribed: false,
            speedLabel: '${p.speedMultiplier.toStringAsFixed(1)}x',
          ),
        );
      }
    });
  }

  Future<void> _cancelTranscription() async {
    _jobSub?.cancel();
    await widget.bridge.cancelTranscription();
    if (!mounted) return;
    setState(() {
      _isTranscribing = false;
      _statusMessage = 'تم إيقاف عملية النسخ.';
    });
  }

  @override
  void dispose() {
    _jobSub?.cancel();
    _nativeSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final model = ModelManager.byId(widget.activeModelId);
    final chunks = VadChunkPlanner.plan(totalDurationMs: widget.recording.durationMs);
    final estMins = ModelManager.estimateTranscribeMinutes(
      durationMinutes: (widget.recording.durationMs / 60000).round().clamp(1, 180),
      model: model,
      cpuFactor: 1.15,
    );
    final hasRealAudio = widget.recording.filePath != null;
    final isRealReady = widget.engineStatus.isReadyToTranscribe && hasRealAudio;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'النسخ السريع والتلخيص',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: const Color(0xFF10B981).withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: const Text(
                  'محلي 100%',
                  style: TextStyle(
                    fontSize: 12,
                    color: Color(0xFF10B981),
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Model prompt banner if real audio exists but model not loaded yet
          if (!widget.engineStatus.isReadyToTranscribe) ...[
            Container(
              padding: const EdgeInsets.all(12),
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                ),
              ),
              child: Row(
                children: [
                  const Icon(Icons.download_for_offline_outlined,
                      color: Color(0xFFD97706)),
                  const SizedBox(width: 10),
                  const Expanded(
                    child: Text(
                      'لتشغيل النسخ الفعلي بدون إنترنت، استورد ملف ggml-*.bin مجاناً من تبويب النماذج.',
                      style: TextStyle(fontSize: 12, height: 1.4),
                    ),
                  ),
                  TextButton(
                    onPressed: widget.onOpenModels,
                    child: const Text('النماذج'),
                  ),
                ],
              ),
            ),
          ],

          // 3-Hour Lightning Pipeline Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.bolt_rounded, color: Color(0xFFE8282B)),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        isRealReady
                            ? 'النسخ الحقيقي عبر whisper.cpp'
                            : 'محرك النسخ الفائق (${model.name})',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      '${chunks.length} شريحة',
                      style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  'المدة: ${formatMs(widget.recording.durationMs)} • الزمن التقديري بعد تخطي الصمت: ~${estMins < 1 ? '${(estMins * 60).round()} ثانية' : '${estMins.toStringAsFixed(1)} دقيقة'}',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final entry in const [
                      ('ar', 'عربي'),
                      ('auto', 'تلقائي'),
                      ('en', 'English'),
                    ])
                      ChoiceChip(
                        label: Text(entry.$2, style: const TextStyle(fontSize: 12)),
                        selected: _selectedLanguage == entry.$1,
                        onSelected: _isTranscribing
                            ? null
                            : (_) => setState(() => _selectedLanguage = entry.$1),
                        selectedColor: const Color(0xFFE8282B),
                        labelStyle: TextStyle(
                          color: _selectedLanguage == entry.$1
                              ? Colors.white
                              : null,
                        ),
                        side: BorderSide.none,
                        visualDensity: VisualDensity.compact,
                      ),
                  ],
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _isTranscribing && _progressFraction <= 0.02
                          ? null
                          : _progressFraction.clamp(0.0, 1.0),
                      minHeight: 7,
                      color: const Color(0xFFE8282B),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _statusMessage!,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                  if (_silenceRemovedPct > 0 || _lastSpeed > 0)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        'السرعة: ${_lastSpeed.toStringAsFixed(1)}x • صمت مُزال: ${_silenceRemovedPct.toStringAsFixed(0)}%',
                        style: const TextStyle(
                          fontSize: 12,
                          color: Color(0xFF10B981),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed:
                            _isTranscribing ? null : _startLightningTranscription,
                        style: FilledButton.styleFrom(
                          backgroundColor: const Color(0xFFE8282B),
                          foregroundColor: Colors.white,
                        ),
                        icon: const Icon(Icons.speed_rounded, size: 18),
                        label: Text(
                          _isTranscribing
                              ? 'جارٍ النسخ محلياً...'
                              : isRealReady
                                  ? 'ابدأ النسخ الحقيقي بدون إنترنت'
                                  : 'تشغيل خطة النسخ بدون إنترنت',
                        ),
                      ),
                    ),
                    if (_isTranscribing) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: _cancelTranscription,
                        child: const Text('إيقاف'),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Executive Summary Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.auto_awesome,
                        color: Color(0xFFE8282B), size: 20),
                    const SizedBox(width: 6),
                    const Expanded(
                      child: Text(
                        'الملخص التنفيذي الفوري',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                      ),
                    ),
                    TextButton(
                      onPressed: _isSummarizing ? null : _runOfflineSummary,
                      child: const Text('إعادة التلخيص'),
                    ),
                  ],
                ),
                if (_isSummarizing)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_summary == null || _summary!.executiveBullets.isEmpty)
                  Text(
                    'لا يوجد نص كافٍ للتلخيص بعد.',
                    style: TextStyle(fontSize: 13, color: cs.onSurfaceVariant),
                  )
                else ...[
                  Text(
                    'تم محلياً في ${_summary!.elapsedMs.toStringAsFixed(1)} مللي ثانية • ضغط ${_summary!.compressionPercent}% • ${_summary!.originalWords} كلمة',
                    style: const TextStyle(
                      fontSize: 12,
                      color: Color(0xFF10B981),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ..._summary!.executiveBullets.map(
                    (b) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '•  ',
                            style: TextStyle(
                              color: Color(0xFFE8282B),
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Expanded(
                            child: Text(b,
                                style: const TextStyle(fontSize: 14, height: 1.5)),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_summary!.actionItems.isNotEmpty) ...[
                    const Divider(height: 22),
                    const Text(
                      'المهام والقرارات المستخرجة',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    ..._summary!.actionItems.map(
                      (a) => Container(
                        width: double.infinity,
                        margin: const EdgeInsets.only(bottom: 6),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(a,
                            style: const TextStyle(fontSize: 13, height: 1.45)),
                      ),
                    ),
                  ],
                  if (_summary!.keywords.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _summary!.keywords
                          .map(
                            (k) => Chip(
                              label: Text('#$k',
                                  style: const TextStyle(fontSize: 12)),
                              side: BorderSide.none,
                              visualDensity: VisualDensity.compact,
                            ),
                          )
                          .toList(),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
