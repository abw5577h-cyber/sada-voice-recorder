import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/model_manager.dart';
import '../services/offline_summarizer.dart';
import '../services/offline_transcriber.dart';

class SummaryScreen extends StatefulWidget {
  final RecordingItem recording;
  final String activeModelId;
  final void Function(RecordingItem updated) onRecordingUpdated;

  const SummaryScreen({
    super.key,
    required this.recording,
    required this.activeModelId,
    required this.onRecordingUpdated,
  });

  @override
  State<SummaryScreen> createState() => _SummaryScreenState();
}

class _SummaryScreenState extends State<SummaryScreen> {
  final OfflineTranscriptionPipeline _pipeline = OfflineTranscriptionPipeline();
  StreamSubscription<TranscriptionProgress>? _jobSub;
  bool _isSummarizing = false;
  bool _isTranscribing = false;
  TranscriptionProgress? _progress;
  SummaryResult? _summary;

  @override
  void initState() {
    super.initState();
    _summary = widget.recording.summary;
    if (_summary == null && widget.recording.segments.isNotEmpty) {
      _runOfflineSummary();
    }
  }

  @override
  void didUpdateWidget(covariant SummaryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.recording.id != widget.recording.id) {
      _summary = widget.recording.summary;
      _progress = null;
      if (_summary == null && widget.recording.segments.isNotEmpty) {
        _runOfflineSummary();
      }
    }
  }

  Future<void> _runOfflineSummary() async {
    final text = widget.recording.fullTranscriptText;
    if (text.trim().isEmpty) return;
    setState(() => _isSummarizing = true);
    final res = await OfflineSummarizer.summarizeAsync(text, maxBullets: 4);
    if (!mounted) return;
    setState(() {
      _summary = res;
      _isSummarizing = false;
    });
    widget.onRecordingUpdated(widget.recording.copyWith(summary: res));
  }

  void _startLightningTranscription() {
    if (_isTranscribing) return;
    final model = ModelManager.byId(widget.activeModelId);
    setState(() => _isTranscribing = true);

    _jobSub?.cancel();
    _jobSub = _pipeline
        .runChunkedJob(recording: widget.recording, model: model)
        .listen((p) {
      if (!mounted) return;
      setState(() {
        _progress = p;
        if (p.isCompleted) _isTranscribing = false;
      });
      if (p.isCompleted && widget.recording.segments.isEmpty) {
        final updated = widget.recording.copyWith(
          segments: p.partialSegments,
          isTranscribed: true,
          speedLabel: '${p.speedMultiplier.toStringAsFixed(1)}x',
        );
        widget.onRecordingUpdated(updated);
      }
    });
  }

  @override
  void dispose() {
    _jobSub?.cancel();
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
                        'محرك النسخ الفائق (${model.name})',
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
                  'المدة: ${formatMs(widget.recording.durationMs)} • الزمن التقديري بعد تخطي الصمت (Silero VAD): ~${estMins < 1 ? '${(estMins * 60).round()} ثانية' : '${estMins.toStringAsFixed(1)} دقيقة'}',
                  style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant, height: 1.4),
                ),
                if (_progress != null) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: LinearProgressIndicator(
                      value: _progress!.fraction,
                      minHeight: 7,
                      color: const Color(0xFFE8282B),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    _progress!.stageLabel,
                    style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                  ),
                ],
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _isTranscribing ? null : _startLightningTranscription,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFE8282B),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.speed_rounded, size: 18),
                    label: Text(
                      _isTranscribing
                          ? 'جارٍ تقسيم ومعالجة الصوت...'
                          : 'تشغيل خطة النسخ الفائق بدون إنترنت',
                    ),
                  ),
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
                    const Icon(Icons.auto_awesome, color: Color(0xFFE8282B), size: 20),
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
                            child: Text(b, style: const TextStyle(fontSize: 14, height: 1.5)),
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
                        child: Text(a, style: const TextStyle(fontSize: 13, height: 1.45)),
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
                              label: Text('#$k', style: const TextStyle(fontSize: 12)),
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
