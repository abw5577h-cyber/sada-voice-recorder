import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/native_audio_bridge.dart';
import '../services/offline_transcriber.dart';
import '../widgets/waveform_painter.dart';

class PlayerTranscriptScreen extends StatefulWidget {
  final RecordingItem recording;
  final NativeAudioBridge bridge;
  final VoidCallback onOpenSummary;

  const PlayerTranscriptScreen({
    super.key,
    required this.recording,
    required this.bridge,
    required this.onOpenSummary,
  });

  @override
  State<PlayerTranscriptScreen> createState() => _PlayerTranscriptScreenState();
}

class _PlayerTranscriptScreenState extends State<PlayerTranscriptScreen> {
  static const List<Color> _speakerColors = [
    Color(0xFFE8282B),
    Color(0xFF2563EB),
    Color(0xFF059669),
    Color(0xFFD97706),
  ];

  bool _isPlaying = false;
  double _progress = 0.0;
  double _speed = 1.0;
  bool _skipSilence = true;
  String _query = '';
  Timer? _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted || !_isPlaying) return;
      final durMs = widget.recording.durationMs.clamp(1000, 10800000);
      setState(() {
        _progress += (250 * _speed) / durMs;
        if (_progress >= 1.0) {
          _progress = 0.0;
          _isPlaying = false;
        }
      });
    });
  }

  Future<void> _togglePlay() async {
    final path = widget.recording.filePath;
    if (_isPlaying) {
      if (path != null) await widget.bridge.pausePlayback();
      setState(() => _isPlaying = false);
      return;
    }
    if (path != null) {
      final seekMs = (_progress * widget.recording.durationMs).round();
      await widget.bridge.play(filePath: path, positionMs: seekMs, speed: _speed);
    }
    setState(() => _isPlaying = true);
  }

  Future<void> _seekToMs(int ms) async {
    final dur = widget.recording.durationMs.clamp(1, 10800000);
    setState(() {
      _progress = (ms / dur).clamp(0.0, 1.0);
    });
    if (widget.recording.filePath != null) {
      await widget.bridge.seekTo(ms);
    }
  }

  void _cycleSpeed() {
    const speeds = [1.0, 1.25, 1.5, 2.0, 0.75];
    final next = speeds[(speeds.indexOf(_speed) + 1) % speeds.length];
    setState(() => _speed = next);
    widget.bridge.setSpeed(next);
  }

  Future<void> _copySrt() async {
    final srt = OfflineTranscriptionPipeline.exportSrt(widget.recording.segments);
    await Clipboard.setData(ClipboardData(text: srt));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('تم نسخ النص بصيغة SRT إلى الحافظة')),
    );
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final rec = widget.recording;
    final curMs = (_progress * rec.durationMs).round();
    final q = _query.trim().toLowerCase();
    final filtered = rec.segments
        .where((s) =>
            q.isEmpty ||
            s.text.toLowerCase().contains(q) ||
            s.speakerName.toLowerCase().contains(q))
        .toList();

    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              rec.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            Text(
              '${formatMs(curMs)} / ${formatMs(rec.durationMs)}',
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurfaceVariant,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
        actions: [
          TextButton.icon(
            onPressed: widget.onOpenSummary,
            icon: const Icon(Icons.auto_awesome, size: 18, color: Color(0xFFE8282B)),
            label: const Text(
              'تلخيص',
              style: TextStyle(
                color: Color(0xFFE8282B),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              children: [
                GestureDetector(
                  onTapDown: (d) {
                    final box = context.findRenderObject() as RenderBox?;
                    final width = (box?.size.width ?? 320) - 32;
                    final frac = ((width - d.localPosition.dx) / width).clamp(0.0, 1.0);
                    _seekToMs((frac * rec.durationMs).round());
                  },
                  child: Container(
                    height: 62,
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: CustomPaint(
                      painter: ScrubberWaveformPainter(
                        progress: _progress,
                        bookmarkFractions: rec.bookmarksMs
                            .map((b) => b / rec.durationMs.clamp(1, 10800000))
                            .toList(),
                        isDark: isDark,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  onChanged: (v) => setState(() => _query = v),
                  decoration: InputDecoration(
                    hintText: 'ابحث داخل النص المنسوخ...',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    isDense: true,
                    filled: true,
                    fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: filtered.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        'لا يوجد نص منسوخ بعد لهذا التسجيل.\nافتح تبويب «التلخيص» لتشغيل خطة النسخ السريع بدون إنترنت.',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: cs.onSurfaceVariant),
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final seg = filtered[index];
                      final color =
                          _speakerColors[(seg.speakerId - 1) % _speakerColors.length];
                      return InkWell(
                        onTap: () => _seekToMs(seg.startMs),
                        borderRadius: BorderRadius.circular(18),
                        child: Container(
                          padding: const EdgeInsets.all(13),
                          decoration: BoxDecoration(
                            color: cs.surface,
                            borderRadius: BorderRadius.circular(18),
                            border: Border.all(
                              color: cs.outlineVariant.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CircleAvatar(
                                    radius: 11,
                                    backgroundColor: color,
                                    child: Text(
                                      '${seg.speakerId}',
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    seg.speakerName,
                                    style: TextStyle(
                                      fontSize: 13,
                                      color: color,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  const Spacer(),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(12),
                                    ),
                                    child: Text(
                                      seg.formattedStart,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: cs.onSurfaceVariant,
                                        fontFeatures: const [
                                          FontFeature.tabularFigures(),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Text(
                                seg.text,
                                style: const TextStyle(fontSize: 14, height: 1.55),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4))),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                TextButton(
                  onPressed: _cycleSpeed,
                  child: Text(
                    '${_speed.toStringAsFixed(_speed == 1.25 ? 2 : 1)}x',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                ),
                TextButton(
                  onPressed: () => setState(() => _skipSilence = !_skipSilence),
                  child: Text(
                    'تخطي الصمت',
                    style: TextStyle(
                      color: _skipSilence
                          ? const Color(0xFFE8282B)
                          : cs.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FloatingActionButton.small(
                  onPressed: _togglePlay,
                  backgroundColor: const Color(0xFFE8282B),
                  foregroundColor: Colors.white,
                  child: Icon(
                    _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                  ),
                ),
                TextButton(
                  onPressed: _copySrt,
                  child: const Text('تصدير SRT'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
