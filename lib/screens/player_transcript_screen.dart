import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/model_manager.dart';
import '../services/native_audio_bridge.dart';
import '../services/offline_summarizer.dart';
import '../services/offline_transcriber.dart';
import '../widgets/waveform_painter.dart';

/// Faithfully reproduces Samsung Voice Recorder Playback, Bookmarks/Notes,
/// Expandable Controls Dock, and Galaxy AI-style Summary Bottom Sheet
/// (Screenshots 2, 3, and 4) — all working 100% offline.
class PlayerTranscriptScreen extends StatefulWidget {
  final RecordingItem recording;
  final NativeAudioBridge bridge;
  final WhisperEngineStatus engineStatus;
  final String activeModelId;
  final bool isDark;
  final ValueChanged<RecordingItem> onRecordingUpdated;
  final VoidCallback onOpenModels;
  final VoidCallback? onDeleteRecording;

  const PlayerTranscriptScreen({
    super.key,
    required this.recording,
    required this.bridge,
    required this.engineStatus,
    required this.activeModelId,
    required this.isDark,
    required this.onRecordingUpdated,
    required this.onOpenModels,
    this.onDeleteRecording,
  });

  @override
  State<PlayerTranscriptScreen> createState() => _PlayerTranscriptScreenState();
}

class _PlayerTranscriptScreenState extends State<PlayerTranscriptScreen> {
  // Soft pastel speaker avatars matching Screenshots 2 & 4 (pink, lavender, mint, amber).
  static const List<Color> _speakerAvatars = [
    Color(0xFFFF8FAB),
    Color(0xFFB39DDB),
    Color(0xFF80CBC4),
    Color(0xFFFFCC80),
  ];

  late RecordingItem _rec;
  bool _isPlaying = false;
  bool _controlsExpanded = false;
  bool _showBookmarksPanel = false;
  bool _voiceEnhance = false;
  bool _repeatEnabled = false;
  bool _skipSilence = false;
  bool _searching = false;
  String _query = '';
  double _progress = 0.0;
  double _speed = 1.0;
  Timer? _tick;

  // Real offline whisper.cpp transcription state
  StreamSubscription<NativeWhisperEvent>? _nativeSub;
  bool _isTranscribing = false;
  double _transProgress = 0.0;
  String? _transStatus;
  double _transSpeed = 0.0;
  double _silenceRemovedPct = 0.0;
  final String _selectedLang = 'ar';

  @override
  void initState() {
    super.initState();
    _rec = widget.recording;
    if (_rec.durationMs > 0) {
      _progress = (35800 / _rec.durationMs).clamp(0.0, 0.35);
    }
    _tick = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (!mounted || !_isPlaying) return;
      final durMs = _rec.durationMs.clamp(1000, 10_800_000);
      setState(() {
        _progress += (200 * _speed) / durMs;
        if (_progress >= 1.0) {
          if (_repeatEnabled) {
            _progress = 0.0;
          } else {
            _progress = 0.0;
            _isPlaying = false;
          }
        }
      });
    });
    _nativeSub = widget.bridge.whisperEventStream.listen(_handleNativeEvent);
  }

  @override
  void dispose() {
    _tick?.cancel();
    _nativeSub?.cancel();
    super.dispose();
  }

  void _updateRec(RecordingItem next) {
    setState(() => _rec = next);
    widget.onRecordingUpdated(next);
  }

  void _handleNativeEvent(NativeWhisperEvent ev) {
    if (!mounted) return;
    if (ev.isError) {
      setState(() {
        _isTranscribing = false;
        _transStatus = ev.errorMessage;
      });
      return;
    }
    setState(() {
      _transProgress = ev.isCompleted ? 1.0 : ev.fraction;
      _transSpeed = ev.speedMultiplier;
      _silenceRemovedPct = ev.silenceRemovedPct;
      _transStatus = ev.isCompleted
          ? 'اكتمل النسخ (${ev.processedChunks} شريحة • ${ev.speedMultiplier.toStringAsFixed(1)}x)'
          : 'شريحة ${ev.processedChunks} • إزالة صمت ${ev.silenceRemovedPct.toStringAsFixed(0)}%';
      if (ev.isCompleted) _isTranscribing = false;
    });
    if (ev.segments.isNotEmpty) {
      final updated = _rec.copyWith(
        segments: ev.segments,
        isTranscribed: ev.isCompleted,
        speedLabel: '${ev.speedMultiplier.toStringAsFixed(1)}x',
      );
      _updateRec(updated);
      if (ev.isCompleted) {
        _generateSummary(updated);
      }
    }
  }

  Future<void> _generateSummary(RecordingItem target) async {
    final text = target.fullTranscriptText;
    if (text.trim().isEmpty) return;
    final res = await OfflineSummarizer.summarizeAsync(
      text,
      segments: target.segments,
      maxBullets: 5,
    );
    if (!mounted) return;
    _updateRec(target.copyWith(summary: res));
  }

  Future<void> _togglePlay() async {
    final path = _rec.filePath;
    if (_isPlaying) {
      if (path != null) await widget.bridge.pausePlayback();
      setState(() => _isPlaying = false);
      return;
    }
    if (path != null) {
      final seekMs = (_progress * _rec.durationMs).round();
      await widget.bridge.play(filePath: path, positionMs: seekMs, speed: _speed);
    }
    setState(() => _isPlaying = true);
  }

  Future<void> _seekToMs(int ms) async {
    final dur = _rec.durationMs.clamp(1, 10_800_000);
    final clamped = ms.clamp(0, dur);
    setState(() => _progress = clamped / dur);
    if (_rec.filePath != null) await widget.bridge.seekTo(clamped);
  }

  void _jumpBySeconds(int deltaSec) {
    final curMs = (_progress * _rec.durationMs).round();
    _seekToMs(curMs + deltaSec * 1000);
  }

  void _showSpeedPicker() {
    const speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'سرعة التشغيل',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: speeds.map((s) {
                  final active = (_speed - s).abs() < 0.01;
                  return ChoiceChip(
                    label: Text('${s.toStringAsFixed(s % 0.5 == 0 ? 1 : 2)}x'),
                    selected: active,
                    selectedColor: const Color(0xFFEA3A2E),
                    labelStyle: TextStyle(
                      color: active ? Colors.white : null,
                      fontWeight: FontWeight.w700,
                    ),
                    side: BorderSide.none,
                    onSelected: (_) {
                      setState(() => _speed = s);
                      widget.bridge.setSpeed(s);
                      Navigator.pop(ctx);
                    },
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _addBookmarkAtCurrent() {
    final curMs = (_progress * _rec.durationMs).round();
    String quote = '';
    for (final s in _rec.segments) {
      if (curMs >= s.startMs - 5000 && curMs <= s.endMs + 5000) {
        quote = s.text;
        break;
      }
    }
    if (quote.isEmpty && _rec.segments.isNotEmpty) {
      quote = _rec.segments.first.text;
    }
    final next = [
      ..._rec.effectiveBookmarks,
      BookmarkEntry(timeMs: curMs, quote: quote),
    ]..sort((a, b) => a.timeMs.compareTo(b.timeMs));
    _updateRec(_rec.copyWith(bookmarks: next));
    setState(() => _showBookmarksPanel = true);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('أُضيفت علامة عند ${formatShortMs(curMs)}')),
    );
  }

  void _removeBookmark(int idx) {
    final list = List<BookmarkEntry>.from(_rec.effectiveBookmarks);
    if (idx < 0 || idx >= list.length) return;
    list.removeAt(idx);
    _updateRec(_rec.copyWith(bookmarks: list));
  }

  Future<void> _editBookmarkNote(int idx) async {
    final list = List<BookmarkEntry>.from(_rec.effectiveBookmarks);
    if (idx < 0 || idx >= list.length) return;
    final controller = TextEditingController(text: list[idx].note);
    final saved = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('ملاحظة عند ${list[idx].formattedTime}'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 3,
          decoration: const InputDecoration(
            hintText: 'اكتب ملاحظتك هنا...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            style: FilledButton.styleFrom(
              backgroundColor: const Color(0xFFEA3A2E),
              foregroundColor: Colors.white,
            ),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    if (saved != null) {
      list[idx] = list[idx].copyWith(note: saved);
      _updateRec(_rec.copyWith(bookmarks: list));
    }
  }

  Future<void> _startRealTranscription() async {
    if (_isTranscribing) return;
    var status = await widget.bridge.getWhisperStatus();
    if (!status.isReadyToTranscribe && status.whisperCompiled) {
      final path = await widget.bridge.ensureBundledModel();
      if (path != null) {
        status = await widget.bridge.getWhisperStatus();
      }
    }
    if (!_rec.isDemoData &&
        _rec.filePath != null &&
        status.isReadyToTranscribe) {
      setState(() {
        _isTranscribing = true;
        _transProgress = 0.02;
        _transStatus = 'جارٍ فك ترميز الصوت وتقليم الصمت عبر C++ VAD...';
      });
      await widget.bridge.transcribeFileNative(
        audioPath: _rec.filePath!,
        language: _selectedLang,
      );
      return;
    }

    if (!status.isReadyToTranscribe) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text(
            'جارٍ تهيئة نموذج النسخ المحلي... جرّب مرة أخرى أو افتح النماذج لاستيراد ggml-base-q5_1.bin.',
          ),
          action: SnackBarAction(
            label: 'النماذج',
            onPressed: widget.onOpenModels,
          ),
        ),
      );
      return;
    }

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('هذا مثال تجريبي — سجّل صوتاً أو استورد ملفاً صوتياً لنسخه فعلياً.'),
      ),
    );
  }

  Future<void> _exportFormat(String format) async {
    final String content;
    switch (format) {
      case 'srt':
        content = OfflineTranscriptionPipeline.exportSrt(_rec.segments);
      case 'vtt':
        content = OfflineTranscriptionPipeline.exportVtt(_rec.segments);
      case 'md':
        content = OfflineTranscriptionPipeline.exportMarkdown(_rec);
      default:
        content = OfflineTranscriptionPipeline.exportTxt(_rec);
    }
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('تم نسخ النص بصيغة ${format.toUpperCase()} إلى الحافظة')),
    );
  }

  /// Opens Screenshot 3 — Samsung Galaxy AI iridescent pastel Summary sheet!
  void _openSummarySheet() async {
    if (_rec.summary == null && _rec.segments.isNotEmpty) {
      await _generateSummary(_rec);
    }
    if (!mounted) return;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _SamsungSummarySheet(
        recording: _rec,
        isDark: widget.isDark,
        activeModelId: widget.activeModelId,
        engineStatus: widget.engineStatus,
        isTranscribing: _isTranscribing,
        transStatus: _transStatus,
        transProgress: _transProgress,
        transSpeed: _transSpeed,
        silenceRemovedPct: _silenceRemovedPct,
        onStartTranscribe: () {
          Navigator.pop(ctx);
          _startRealTranscription();
        },
        onOpenModels: () {
          Navigator.pop(ctx);
          widget.onOpenModels();
        },
        onResummarize: () async {
          await _generateSummary(_rec);
          if (ctx.mounted) Navigator.pop(ctx);
          if (mounted) _openSummarySheet();
        },
        onSeekToMs: (ms) {
          Navigator.pop(ctx);
          _seekToMs(ms);
        },
        onCopySummary: () async {
          final text = _rec.summary?.toPlainText() ?? _rec.fullTranscriptText;
          await Clipboard.setData(ClipboardData(text: text));
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('تم نسخ الملخص إلى الحافظة')),
          );
        },
        onAddSummaryToNote: () {
          final sum = _rec.summary?.toPlainText() ?? '';
          if (sum.isEmpty) return;
          final list = [
            ..._rec.effectiveBookmarks,
            BookmarkEntry(
              timeMs: (_progress * _rec.durationMs).round(),
              quote: 'ملخص تلقائي',
              note: sum,
            ),
          ];
          _updateRec(_rec.copyWith(bookmarks: list));
          Navigator.pop(ctx);
          setState(() => _showBookmarksPanel = true);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final bg = isDark ? const Color(0xFF0E0909) : Colors.white;
    final fg = isDark ? const Color(0xFFF7F3F3) : const Color(0xFF141417);
    final dim = isDark ? const Color(0xFF5D4C4C) : const Color(0xFFC9C7CD);
    final muted = isDark ? const Color(0xFFA89C9C) : const Color(0xFF7B7A82);
    final dockBg = isDark ? const Color(0xFF1E1515) : Colors.white;

    final curMs = (_progress * _rec.durationMs).round();
    final curFull = formatMs(curMs, showTenths: true);
    final splitIdx = curFull.indexOf(':');
    final leadingPart = splitIdx >= 0 ? curFull.substring(0, splitIdx + 1) : '';
    final activePart = splitIdx >= 0 ? curFull.substring(splitIdx + 1) : curFull;

    final q = _query.trim().toLowerCase();
    final visibleSegments = _rec.segments
        .where((s) =>
            q.isEmpty ||
            s.text.toLowerCase().contains(q) ||
            s.speakerName.toLowerCase().contains(q))
        .toList();
    final bookmarks = _rec.effectiveBookmarks;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // Subtle bottom ambient pastel wash matching Screenshots 2 & 4
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            height: 220,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: isDark
                        ? [Colors.transparent, const Color(0xFF1C1014)]
                        : [Colors.white, const Color(0xFFFDF3F7)],
                  ),
                ),
              ),
            ),
          ),

          SafeArea(
            child: Column(
              children: [
                // Top bar matching Screenshots 2, 3, 4: Back, Title, ✨ AI, 🔍 Search, ⋮ Menu
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(Icons.chevron_right_rounded, color: fg, size: 30),
                      ),
                      if (_searching)
                        Expanded(
                          child: TextField(
                            autofocus: true,
                            onChanged: (v) => setState(() => _query = v),
                            style: TextStyle(color: fg, fontSize: 15),
                            decoration: InputDecoration(
                              hintText: 'بحث في النص...',
                              hintStyle: TextStyle(color: muted),
                              border: InputBorder.none,
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: Text(
                            _rec.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
                        ),
                      IconButton(
                        tooltip: 'الملخص الذكي بدون إنترنت',
                        onPressed: _openSummarySheet,
                        icon: Icon(Icons.auto_awesome, color: fg, size: 22),
                      ),
                      IconButton(
                        onPressed: () {
                          setState(() {
                            _searching = !_searching;
                            if (!_searching) _query = '';
                          });
                        },
                        icon: Icon(
                          _searching ? Icons.close_rounded : Icons.search_rounded,
                          color: fg,
                          size: 23,
                        ),
                      ),
                      PopupMenuButton<String>(
                        icon: Icon(Icons.more_vert_rounded, color: fg),
                        onSelected: (v) async {
                          if (v == 'transcribe') _startRealTranscription();
                          if (v == 'models') widget.onOpenModels();
                          if (v == 'srt' || v == 'txt' || v == 'vtt' || v == 'md') {
                            _exportFormat(v);
                          }
                          if (v == 'delete' && widget.onDeleteRecording != null) {
                            final nav = Navigator.of(context);
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('حذف التسجيل؟'),
                                content: Text(
                                  'سيتم حذف «${_rec.title}» وملفه الصوتي نهائياً من الهاتف.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('إلغاء'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    style: FilledButton.styleFrom(
                                      backgroundColor: const Color(0xFFD9303E),
                                      foregroundColor: Colors.white,
                                    ),
                                    child: const Text('حذف'),
                                  ),
                                ],
                              ),
                            );
                            if (ok == true) {
                              if (_isPlaying) await widget.bridge.pausePlayback();
                              widget.onDeleteRecording!();
                              if (mounted) nav.pop();
                            }
                          }
                        },
                        itemBuilder: (_) => [
                          const PopupMenuItem(
                            value: 'transcribe',
                            child: Text('نسخ الصوت إلى نص (بدون إنترنت)'),
                          ),
                          const PopupMenuItem(value: 'srt', child: Text('تصدير ترجمة SRT')),
                          const PopupMenuItem(value: 'txt', child: Text('تصدير نص TXT')),
                          const PopupMenuItem(value: 'md', child: Text('تصدير Markdown')),
                          const PopupMenuItem(value: 'models', child: Text('إدارة نماذج .bin')),
                          if (widget.onDeleteRecording != null)
                            const PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  Icon(Icons.delete_outline_rounded,
                                      color: Color(0xFFD9303E), size: 19),
                                  SizedBox(width: 8),
                                  Text('حذف التسجيل',
                                      style: TextStyle(color: Color(0xFFD9303E))),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Large thin timer row: 00:35.8 / 15:35.8   (i)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 18, 4),
                  child: Row(
                    children: [
                      Directionality(
                        textDirection: TextDirection.ltr,
                        child: RichText(
                          text: TextSpan(
                            style: const TextStyle(
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                            children: [
                              TextSpan(
                                text: leadingPart,
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w300,
                                  color: dim,
                                ),
                              ),
                              TextSpan(
                                text: activePart,
                                style: TextStyle(
                                  fontSize: 32,
                                  fontWeight: FontWeight.w400,
                                  color: fg,
                                ),
                              ),
                              TextSpan(
                                text: '  / ${formatMs(_rec.durationMs, showTenths: true)}',
                                style: TextStyle(fontSize: 13.5, color: muted),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        tooltip: 'تفاصيل التسجيل',
                        onPressed: () {
                          showDialog<void>(
                            context: context,
                            builder: (ctx) => AlertDialog(
                              title: Text(_rec.title),
                              content: Text(
                                'المدة: ${formatMs(_rec.durationMs)}\n'
                                'الحجم: ${_rec.sizeMb.toStringAsFixed(1)} MB\n'
                                'الوضع: ${_rec.mode.arabicLabel}\n'
                                'السرعة المسجلة: ${_rec.speedLabel}',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('إغلاق'),
                                ),
                              ],
                            ),
                          );
                        },
                        icon: Icon(Icons.info_outline_rounded, color: muted, size: 22),
                      ),
                    ],
                  ),
                ),

                // Inline transcription progress bar if running
                if (_isTranscribing || _transStatus != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEA3A2E).withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  _transStatus ?? 'جارٍ النسخ محلياً...',
                                  style: TextStyle(fontSize: 12, color: fg),
                                ),
                              ),
                              if (_isTranscribing)
                                TextButton(
                                  onPressed: () => widget.bridge.cancelTranscription(),
                                  child: const Text('إلغاء',
                                      style: TextStyle(color: Color(0xFFEA3A2E))),
                                ),
                            ],
                          ),
                          if (_isTranscribing)
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: LinearProgressIndicator(
                                value: _transProgress <= 0.02 ? null : _transProgress,
                                color: const Color(0xFFEA3A2E),
                                minHeight: 4,
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),

                // Either inline Bookmarks Card (Screenshot 2) OR full hairline Waveform Scrubber (Screenshot 4)
                if (_showBookmarksPanel)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                    child: _InlineBookmarksCard(
                      bookmarks: bookmarks,
                      isDark: isDark,
                      fg: fg,
                      muted: muted,
                      onSeek: _seekToMs,
                      onRemove: _removeBookmark,
                      onEditNote: _editBookmarkNote,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.fromLTRB(0, 8, 0, 10),
                    child: SizedBox(
                      height: 82,
                      width: double.infinity,
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          GestureDetector(
                            onHorizontalDragUpdate: (d) {
                              final w = MediaQuery.of(context).size.width;
                              setState(() {
                                _progress =
                                    (_progress - d.delta.dx / (w * 1.4)).clamp(0.0, 1.0);
                              });
                            },
                            onTapDown: (d) {
                              final w = MediaQuery.of(context).size.width;
                              final frac = (d.localPosition.dx / w).clamp(0.0, 1.0);
                              _seekToMs((frac * _rec.durationMs).round());
                            },
                            child: CustomPaint(
                              size: const Size(double.infinity, 74),
                              painter: ScrubberWaveformPainter(
                                progress: _progress,
                                bookmarkFractions: bookmarks
                                    .map((b) =>
                                        b.timeMs / _rec.durationMs.clamp(1, 10_800_000))
                                    .toList(),
                                isDark: isDark,
                              ),
                            ),
                          ),
                          // Floating voice-clean / noise-filter icon overlapping trailing edge (Screenshot 4!)
                          PositionedDirectional(
                            end: 18,
                            child: Material(
                              color: _voiceEnhance
                                  ? const Color(0xFFEDE7F6)
                                  : (isDark
                                      ? const Color(0xFF2B2229)
                                      : const Color(0xFFF3EFF8)),
                              shape: const CircleBorder(),
                              elevation: 1.5,
                              child: InkWell(
                                customBorder: const CircleBorder(),
                                onTap: () {
                                  setState(() => _voiceEnhance = !_voiceEnhance);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(_voiceEnhance
                                          ? 'تم تفعيل تحسين وضوح الصوت وتقليل الضوضاء'
                                          : 'تم إيقاف تحسين الصوت'),
                                      duration: const Duration(milliseconds: 1200),
                                    ),
                                  );
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Icon(
                                    Icons.auto_fix_high_rounded,
                                    size: 19,
                                    color: _voiceEnhance
                                        ? const Color(0xFF6A3DE8)
                                        : fg,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                // Borderless open speaker-diarized transcript (Screenshots 2 & 4!)
                Expanded(
                  child: visibleSegments.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(28),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.subtitles_outlined,
                                    size: 44, color: muted.withValues(alpha: 0.6)),
                                const SizedBox(height: 12),
                                Text(
                                  'لم يُحوَّل هذا التسجيل إلى نص بعد',
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: fg,
                                  ),
                                ),
                                const SizedBox(height: 10),
                                FilledButton.icon(
                                  onPressed: _startRealTranscription,
                                  style: FilledButton.styleFrom(
                                    backgroundColor: const Color(0xFFEA3A2E),
                                    foregroundColor: Colors.white,
                                  ),
                                  icon: const Icon(Icons.bolt_rounded, size: 18),
                                  label: const Text('تحويل الصوت إلى نص بدون إنترنت'),
                                ),
                              ],
                            ),
                          ),
                        )
                      : ListView.separated(
                          padding: EdgeInsets.fromLTRB(
                            20,
                            8,
                            20,
                            _controlsExpanded ? 175 : 112,
                          ),
                          itemCount: visibleSegments.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 18),
                          itemBuilder: (context, index) {
                            final seg = visibleSegments[index];
                            final avatarColor = _speakerAvatars[
                                (seg.speakerId - 1) % _speakerAvatars.length];
                            final hasBm = bookmarks.any(
                              (b) =>
                                  b.timeMs >= seg.startMs - 4000 &&
                                  b.timeMs <= seg.endMs + 4000,
                            );
                            return InkWell(
                              onTap: () => _seekToMs(seg.startMs),
                              borderRadius: BorderRadius.circular(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      CircleAvatar(
                                        radius: 13,
                                        backgroundColor: avatarColor,
                                        child: const Icon(
                                          Icons.person_rounded,
                                          size: 16,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        seg.speakerName,
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                          color: fg,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      Text(
                                        seg.formattedStart,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: muted,
                                          fontFeatures: const [
                                            FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                      const Spacer(),
                                      if (hasBm)
                                        Container(
                                          width: 28,
                                          height: 28,
                                          decoration: BoxDecoration(
                                            color: isDark
                                                ? const Color(0xFF2B2323)
                                                : const Color(0xFFF0EFF3),
                                            shape: BoxShape.circle,
                                          ),
                                          child: Icon(
                                            Icons.bookmark_rounded,
                                            size: 15,
                                            color: fg,
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    seg.text,
                                    style: TextStyle(
                                      fontSize: 14.5,
                                      height: 1.55,
                                      color: fg,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),

          // Floating expandable Samsung pill playback dock (Screenshots 2 & 4!)
          Positioned(
            left: 18,
            right: 18,
            bottom: 18,
            child: SafeArea(
              top: false,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: dockBg,
                  borderRadius: BorderRadius.circular(32),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: isDark ? 0.45 : 0.10),
                      blurRadius: 24,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_controlsExpanded) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 2, 4, 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            _DockUtilityBtn(
                              icon: Icons.bookmark_rounded,
                              badgeText: bookmarks.isNotEmpty
                                  ? '${bookmarks.length}'
                                  : null,
                              label: 'العلامات',
                              active: _showBookmarksPanel,
                              activeColor: const Color(0xFF2D6ADF),
                              fg: fg,
                              muted: muted,
                              onTap: () => setState(
                                () => _showBookmarksPanel = !_showBookmarksPanel,
                              ),
                            ),
                            _DockUtilityBtn(
                              icon: Icons.repeat_rounded,
                              label: 'تكرار',
                              active: _repeatEnabled,
                              activeColor: const Color(0xFF2D6ADF),
                              fg: fg,
                              muted: muted,
                              onTap: () =>
                                  setState(() => _repeatEnabled = !_repeatEnabled),
                            ),
                            _DockUtilityBtn(
                              icon: Icons.voice_over_off_outlined,
                              label: 'تخطي الصمت',
                              active: _skipSilence,
                              activeColor: const Color(0xFF2D6ADF),
                              fg: fg,
                              muted: muted,
                              onTap: () =>
                                  setState(() => _skipSilence = !_skipSilence),
                            ),
                            _DockUtilityBtn(
                              textIcon:
                                  '${_speed.toStringAsFixed(_speed % 0.5 == 0 ? 1 : 2)}x',
                              label: 'السرعة',
                              active: (_speed - 1.0).abs() > 0.01,
                              activeColor: const Color(0xFF2D6ADF),
                              fg: fg,
                              muted: muted,
                              onTap: _showSpeedPicker,
                            ),
                          ],
                        ),
                      ),
                      Divider(
                        height: 1,
                        color: isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.06),
                      ),
                      const SizedBox(height: 6),
                    ],
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        IconButton(
                          tooltip: 'إضافة علامة',
                          onPressed: _addBookmarkAtCurrent,
                          icon: Icon(Icons.bookmark_add_outlined, color: fg, size: 23),
                        ),
                        IconButton(
                          tooltip: 'رجوع 5 ثوانٍ',
                          onPressed: () => _jumpBySeconds(-5),
                          icon: Icon(Icons.replay_5_rounded, color: fg, size: 24),
                        ),
                        InkWell(
                          onTap: _togglePlay,
                          customBorder: const CircleBorder(),
                          child: Container(
                            width: 48,
                            height: 48,
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF332626)
                                  : const Color(0xFFF2F1F5),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                              color: fg,
                              size: 28,
                            ),
                          ),
                        ),
                        IconButton(
                          tooltip: 'تقديم 5 ثوانٍ',
                          onPressed: () => _jumpBySeconds(5),
                          icon: Icon(Icons.forward_5_rounded, color: fg, size: 24),
                        ),
                        IconButton(
                          tooltip: _controlsExpanded ? 'طي الأدوات' : 'توسيع الأدوات',
                          onPressed: () => setState(
                            () => _controlsExpanded = !_controlsExpanded,
                          ),
                          icon: Icon(
                            _controlsExpanded
                                ? Icons.keyboard_arrow_down_rounded
                                : Icons.keyboard_arrow_up_rounded,
                            color: fg,
                            size: 26,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DockUtilityBtn extends StatelessWidget {
  final IconData? icon;
  final String? textIcon;
  final String? badgeText;
  final String label;
  final bool active;
  final Color activeColor;
  final Color fg;
  final Color muted;
  final VoidCallback onTap;

  const _DockUtilityBtn({
    this.icon,
    this.textIcon,
    this.badgeText,
    required this.label,
    required this.active,
    required this.activeColor,
    required this.fg,
    required this.muted,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = active ? activeColor : fg;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              height: 24,
              child: Center(
                child: textIcon != null
                    ? Text(
                        textIcon!,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: color,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      )
                    : Stack(
                        alignment: Alignment.center,
                        children: [
                          Icon(icon, size: 22, color: color),
                          if (badgeText != null)
                            Text(
                              badgeText!,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                        ],
                      ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: active ? activeColor : muted,
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Soft lavender inline Bookmarks & Notes card matching Screenshot 2!
class _InlineBookmarksCard extends StatelessWidget {
  final List<BookmarkEntry> bookmarks;
  final bool isDark;
  final Color fg;
  final Color muted;
  final ValueChanged<int> onSeek;
  final ValueChanged<int> onRemove;
  final ValueChanged<int> onEditNote;

  const _InlineBookmarksCard({
    required this.bookmarks,
    required this.isDark,
    required this.fg,
    required this.muted,
    required this.onSeek,
    required this.onRemove,
    required this.onEditNote,
  });

  @override
  Widget build(BuildContext context) {
    final cardBg = isDark ? const Color(0xFF231A26) : const Color(0xFFF6F1FA);
    final fieldBg = isDark ? const Color(0xFF171119) : Colors.white;

    return Container(
      constraints: const BoxConstraints(maxHeight: 245),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
      ),
      child: bookmarks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'لا توجد علامات مرجعية بعد. اضغط أيقونة العلامة بالأسفل لإضافة ملاحظة زمنية.',
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 13, color: muted),
                ),
              ),
            )
          : ListView.separated(
              shrinkWrap: true,
              itemCount: bookmarks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 10),
              itemBuilder: (context, idx) {
                final b = bookmarks[idx];
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      onPressed: () => onRemove(idx),
                      icon: Icon(Icons.remove_circle_outline_rounded,
                          size: 20, color: muted),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                            onTap: () => onSeek(b.timeMs),
                            child: RichText(
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              text: TextSpan(
                                children: [
                                  TextSpan(
                                    text: '${b.formattedTime}  ',
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w700,
                                      color: idx == 0
                                          ? const Color(0xFF2D6ADF)
                                          : muted,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  TextSpan(
                                    text: b.quote.isNotEmpty
                                        ? b.quote
                                        : 'نقطة محفوظة',
                                    style: TextStyle(fontSize: 13, color: fg),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          InkWell(
                            onTap: () => onEditNote(idx),
                            borderRadius: BorderRadius.circular(14),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: fieldBg,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Text(
                                b.note.isNotEmpty ? b.note : '+ إضافة ملاحظة',
                                style: TextStyle(
                                  fontSize: 13,
                                  color: b.note.isNotEmpty ? fg : muted,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
    );
  }
}

/// Galaxy AI-style iridescent Summary bottom sheet matching Screenshot 3!
class _SamsungSummarySheet extends StatelessWidget {
  final RecordingItem recording;
  final bool isDark;
  final String activeModelId;
  final WhisperEngineStatus engineStatus;
  final bool isTranscribing;
  final String? transStatus;
  final double transProgress;
  final double transSpeed;
  final double silenceRemovedPct;
  final VoidCallback onStartTranscribe;
  final VoidCallback onOpenModels;
  final VoidCallback onResummarize;
  final ValueChanged<int> onSeekToMs;
  final VoidCallback onCopySummary;
  final VoidCallback onAddSummaryToNote;

  const _SamsungSummarySheet({
    required this.recording,
    required this.isDark,
    required this.activeModelId,
    required this.engineStatus,
    required this.isTranscribing,
    required this.transStatus,
    required this.transProgress,
    required this.transSpeed,
    required this.silenceRemovedPct,
    required this.onStartTranscribe,
    required this.onOpenModels,
    required this.onResummarize,
    required this.onSeekToMs,
    required this.onCopySummary,
    required this.onAddSummaryToNote,
  });

  @override
  Widget build(BuildContext context) {
    final fg = isDark ? const Color(0xFFF7F3F3) : const Color(0xFF141417);
    final muted = isDark ? const Color(0xFFA89C9C) : const Color(0xFF6B6A72);
    final sum = recording.summary;
    final model = ModelManager.byId(activeModelId);

    return Container(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.of(context).size.height * 0.84,
      ),
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
        gradient: isDark
            ? const LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [Color(0xFF1B1F30), Color(0xFF1E1722), Color(0xFF161E1D)],
              )
            : const LinearGradient(
                begin: Alignment.topRight,
                end: Alignment.bottomLeft,
                colors: [Color(0xFFE7EEFE), Color(0xFFF7F1FA), Color(0xFFEFF8F4)],
              ),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 10),
            Container(
              width: 38,
              height: 4,
              decoration: BoxDecoration(
                color: fg.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(4),
              ),
            ),
            // Sheet header: ✨ Summary   tune  (i)  X
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 18, 8),
              child: Row(
                children: [
                  const Icon(Icons.auto_awesome,
                      color: Color(0xFF3E68F4), size: 22),
                  const SizedBox(width: 8),
                  Text(
                    'الملخص',
                    style: TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w700,
                      color: fg,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: 'إعادة التلخيص الفوري',
                    onPressed: onResummarize,
                    icon: Icon(Icons.tune_rounded, color: fg, size: 21),
                  ),
                  IconButton(
                    tooltip: 'النماذج المحلية',
                    onPressed: onOpenModels,
                    icon: Icon(Icons.info_outline_rounded, color: fg, size: 21),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: Icon(Icons.close_rounded, color: fg, size: 22),
                  ),
                ],
              ),
            ),

            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Keyword chips (Screenshot 3!)
                    if (sum != null && sum.keywords.isNotEmpty) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: sum.keywords
                            .map(
                              (k) => Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 7),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? Colors.white.withValues(alpha: 0.10)
                                      : const Color(0xFFE4E7F2),
                                  borderRadius: BorderRadius.circular(20),
                                ),
                                child: Text(
                                  k,
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                    color: fg,
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 18),
                    ],

                    // Timestamped summary sections (Screenshot 3!)
                    if (sum != null && sum.sections.isNotEmpty) ...[
                      for (final sec in sum.sections) ...[
                        InkWell(
                          onTap: () => onSeekToMs(sec.startMs),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  sec.title,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: fg,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                sec.formattedStart,
                                style: TextStyle(
                                  fontSize: 13,
                                  color: muted,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final b in sec.bullets)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 5),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('•  ',
                                    style: TextStyle(color: fg, fontSize: 14)),
                                Expanded(
                                  child: Text(
                                    b,
                                    style: TextStyle(
                                      fontSize: 14,
                                      height: 1.48,
                                      color: fg.withValues(alpha: 0.92),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 14),
                      ],
                    ] else ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.06)
                              : Colors.white.withValues(alpha: 0.8),
                          borderRadius: BorderRadius.circular(18),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'لا يوجد ملخص بعد — اضغط لتشغيل النسخ والتلخيص السريع بدون إنترنت',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: fg,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              'المحرك المحدد: ${model.name} (يدعم مقاطع حتى 3 ساعات)',
                              style: TextStyle(fontSize: 12, color: muted),
                            ),
                            const SizedBox(height: 10),
                            FilledButton.icon(
                              onPressed: onStartTranscribe,
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFFEA3A2E),
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.bolt_rounded, size: 18),
                              label: const Text('نسخ وتلخيص الآن (بدون إنترنت)'),
                            ),
                          ],
                        ),
                      ),
                    ],

                    // Action suggestion pills: 🔔 Reminder / 📅 Event (Screenshot 3!)
                    if (sum != null && sum.suggestions.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      for (final sug in sum.suggestions)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: InkWell(
                            onTap: () {
                              Clipboard.setData(ClipboardData(text: sug.label));
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('تم نسخ: ${sug.label}')),
                              );
                            },
                            borderRadius: BorderRadius.circular(24),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: isDark
                                    ? Colors.white.withValues(alpha: 0.08)
                                    : Colors.white,
                                borderRadius: BorderRadius.circular(24),
                                border: Border.all(
                                  color: fg.withValues(alpha: 0.14),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    sug.type == 'event'
                                        ? Icons.calendar_today_outlined
                                        : Icons.notifications_none_rounded,
                                    size: 16,
                                    color: fg,
                                  ),
                                  const SizedBox(width: 8),
                                  Flexible(
                                    child: Text(
                                      sug.label,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: fg,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
            ),

            // Bottom 4-action bar matching Screenshot 3: Copy | Share | Add to note | Engine/Translate
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  TextButton(
                    onPressed: onCopySummary,
                    child: Text('نسخ',
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                  ),
                  TextButton(
                    onPressed: () {
                      final txt = OfflineTranscriptionPipeline.exportMarkdown(recording);
                      Clipboard.setData(ClipboardData(text: txt));
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('تم تجهيز ونسخ التقرير للمشاركة (Markdown)'),
                        ),
                      );
                    },
                    child: Text('مشاركة',
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                  ),
                  TextButton(
                    onPressed: onAddSummaryToNote,
                    child: Text('إضافة لملاحظة',
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                  ),
                  TextButton(
                    onPressed: onStartTranscribe,
                    child: Text('إعادة النسخ',
                        style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
