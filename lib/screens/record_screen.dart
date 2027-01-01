import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/native_audio_bridge.dart';
import '../widgets/waveform_painter.dart';

/// Matches Samsung Voice Recorder full-screen Light & Dark Recording screen (Screenshot 1):
/// - Standard mode: compact AAC-LC 48 kbps (~65 MB for 3 hours)
/// - Interview & Speech-to-Text modes: lossless 16 kHz PCM16 WAV with REAL-TIME
///   live Arabic Whisper transcription displayed on screen as you speak!
class RecordScreen extends StatefulWidget {
  final NativeAudioBridge bridge;
  final bool isDark;
  final RecordingMode initialMode;
  final VoidCallback onToggleTheme;
  final VoidCallback onBack;
  final void Function(RecordingItem saved) onRecordingSaved;

  const RecordScreen({
    super.key,
    required this.bridge,
    required this.isDark,
    this.initialMode = RecordingMode.standard,
    required this.onToggleTheme,
    required this.onBack,
    required this.onRecordingSaved,
  });

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  static const List<Color> _speakerAvatars = [
    Color(0xFFFF8FAB),
    Color(0xFFB39DDB),
    Color(0xFF80CBC4),
    Color(0xFFFFCC80),
  ];

  late RecordingMode _mode;
  bool _isRecording = false;
  bool _isPaused = false;
  bool _usingNativeRecorder = false;
  bool _modelReady = false;
  int _elapsedMs = 0;
  String? _activeFilePath;
  final List<BookmarkEntry> _bookmarks = [];
  List<TranscriptSegment> _liveSegments = [];
  final List<double> _ampHistory = List<double>.filled(54, 0.08, growable: true);
  final ScrollController _transcriptScroll = ScrollController();

  Timer? _uiTimer;
  StreamSubscription<AmplitudeEvent>? _ampSub;
  StreamSubscription<List<TranscriptSegment>>? _liveSub;
  double _phase = 0;

  bool get _isLiveMode =>
      _mode == RecordingMode.interview || _mode == RecordingMode.speechToText;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;

    _uiTimer = Timer.periodic(const Duration(milliseconds: 70), (_) {
      if (!mounted) return;
      setState(() {
        if (_isRecording && !_isPaused) {
          _phase += 0.22;
          if (!_usingNativeRecorder) {
            _elapsedMs = min(10_800_000, _elapsedMs + 70);
            final sim =
                (sin(_phase * 1.45) * 0.4 + cos(_phase * 0.68) * 0.35).abs() + 0.14;
            _pushAmp(sim.clamp(0.08, 0.96));
          }
        }
      });
    });

    _ampSub = widget.bridge.amplitudeStream.listen((event) {
      if (!mounted) return;
      if (event.maxDurationReached) {
        _finishRecording();
        return;
      }
      setState(() {
        _elapsedMs = event.elapsedMs;
        _isPaused = event.isPaused;
        _pushAmp(event.amplitude.clamp(0.06, 1.0));
      });
    });

    _liveSub = widget.bridge.liveTranscriptStream.listen((segs) {
      if (!mounted) return;
      setState(() => _liveSegments = segs);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_transcriptScroll.hasClients) {
          _transcriptScroll.animateTo(
            _transcriptScroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
          );
        }
      });
    });

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _ensureModelLoaded();
      if (mounted) await _startOrTogglePause();
    });
  }

  Future<void> _ensureModelLoaded() async {
    var st = await widget.bridge.getWhisperStatus();
    if (!st.isReadyToTranscribe && st.whisperCompiled) {
      await widget.bridge.ensureBundledModel();
      st = await widget.bridge.getWhisperStatus();
    }
    if (mounted) {
      setState(() => _modelReady = st.isReadyToTranscribe);
    }
  }

  void _pushAmp(double value) {
    _ampHistory.add(value);
    if (_ampHistory.length > 54) _ampHistory.removeAt(0);
  }

  Future<void> _switchMode(RecordingMode nextMode) async {
    if (nextMode == _mode) return;
    final wasLive = _isLiveMode;
    final willBeLive =
        nextMode == RecordingMode.interview || nextMode == RecordingMode.speechToText;
    setState(() => _mode = nextMode);

    // If user toggled between Standard (AAC) and Live STT (WAV/AudioRecord) while recording,
    // ask them to stop or restart cleanly so no partial file is lost.
    if (_isRecording && wasLive != willBeLive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            willBeLive
                ? 'تم اختيار وضع النسخ الحي — اضغط حفظ وابدأ تسجيلاً جديداً لتفعيل النسخ الفوري أثناء الكلام.'
                : 'تم التبديل للوضع القياسي للتسجيل الجديد.',
          ),
        ),
      );
    }
  }

  Future<void> _startOrTogglePause() async {
    if (!_isRecording) {
      final hasPerm = await widget.bridge.requestPermissions();
      final storageDir = await widget.bridge.getStorageDir();
      if (hasPerm && storageDir != null) {
        final ext = _isLiveMode ? 'wav' : 'm4a';
        final path =
            '$storageDir/sada_${DateTime.now().millisecondsSinceEpoch}.$ext';
        final started = await widget.bridge.startRecording(
          filePath: path,
          sampleRate: 16000,
          bitRate: 48000,
          liveTranscribe: _isLiveMode,
          interviewMode: _mode == RecordingMode.interview,
          language: 'ar',
        );
        if (started && mounted) {
          setState(() {
            _isRecording = true;
            _isPaused = false;
            _usingNativeRecorder = true;
            _activeFilePath = path;
            _elapsedMs = 0;
            _bookmarks.clear();
            _liveSegments = [];
          });
          return;
        }
      }
      if (!mounted) return;
      setState(() {
        _isRecording = true;
        _isPaused = false;
        _usingNativeRecorder = false;
        _elapsedMs = 0;
        _bookmarks.clear();
        _liveSegments = [];
      });
      return;
    }

    if (_isPaused) {
      if (_usingNativeRecorder) await widget.bridge.resumeRecording();
      setState(() => _isPaused = false);
    } else {
      if (_usingNativeRecorder) await widget.bridge.pauseRecording();
      setState(() => _isPaused = true);
    }
  }

  Future<void> _finishRecording() async {
    String? savedPath = _activeFilePath;
    int finalDurationMs = _elapsedMs;
    int sizeBytes = ((_elapsedMs / 1000.0) * 6000).round();
    List<TranscriptSegment> finalSegments = List.from(_liveSegments);

    if (_usingNativeRecorder) {
      final result = await widget.bridge.stopRecording();
      if (result != null) {
        savedPath = result['filePath'] as String? ?? savedPath;
        finalDurationMs = (result['durationMs'] as num?)?.toInt() ?? finalDurationMs;
        sizeBytes = (result['sizeBytes'] as num?)?.toInt() ?? sizeBytes;
        final rawSegs = result['liveSegmentsJson'] as String?;
        if (rawSegs != null && rawSegs.isNotEmpty) {
          final parsed = NativeAudioBridge.parseSegmentsJson(rawSegs);
          if (parsed.isNotEmpty) finalSegments = parsed;
        }
      }
    }

    final now = DateTime.now();
    final saved = RecordingItem(
      id: 'rec-${now.millisecondsSinceEpoch}',
      title:
          '${_mode == RecordingMode.interview ? 'مقابلة' : 'صوت'} ${now.year % 100}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}',
      groupLabel: 'اليوم',
      dateLabel:
          'اليوم ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
      filePath: savedPath,
      durationMs: max(1000, finalDurationMs),
      sizeBytes: max(1024, sizeBytes),
      mode: _mode,
      bookmarksMs: _bookmarks.map((b) => b.timeMs).toList(),
      bookmarks: List<BookmarkEntry>.from(_bookmarks),
      segments: finalSegments,
      isTranscribed: finalSegments.isNotEmpty,
      speedLabel: finalSegments.isNotEmpty ? 'حي' : '-',
    );

    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _isPaused = false;
      _usingNativeRecorder = false;
    });
    widget.onRecordingSaved(saved);
  }

  @override
  void dispose() {
    _uiTimer?.cancel();
    _ampSub?.cancel();
    _liveSub?.cancel();
    _transcriptScroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0B0505) : Colors.white;
    final fg = isDark ? const Color(0xFFF9F4F4) : const Color(0xFF141417);
    final dim = isDark ? const Color(0xFF5D4C4C) : const Color(0xFFC9C7CD);
    final muted = isDark ? const Color(0xFFA89696) : const Color(0xFF6B6A72);
    final controlBg = isDark
        ? const Color(0xFF3A2929).withValues(alpha: 0.72)
        : const Color(0xFFF3F3F6);

    final fullTime = formatMs(_elapsedMs, showTenths: true);
    final splitIdx = fullTime.indexOf(':');
    final leadingPart = splitIdx >= 0 ? fullTime.substring(0, splitIdx + 1) : '';
    final activePart = splitIdx >= 0 ? fullTime.substring(splitIdx + 1) : fullTime;

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(
            children: [
              // Minimal top bar
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: widget.onBack,
                    icon: Icon(Icons.chevron_right_rounded, color: fg, size: 32),
                  ),
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: controlBg,
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: RecordingMode.values.map((m) {
                        final active = _mode == m;
                        return GestureDetector(
                          onTap: () => _switchMode(m),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: active ? bg : Colors.transparent,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            child: Text(
                              m == RecordingMode.standard ? 'قياسي' : m.arabicLabel,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight:
                                    active ? FontWeight.w700 : FontWeight.w500,
                                color: active ? fg : muted,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  IconButton(
                    onPressed: widget.onToggleTheme,
                    icon: Icon(
                      isDark
                          ? Icons.wb_sunny_outlined
                          : Icons.nightlight_outlined,
                      color: fg,
                      size: 22,
                    ),
                  ),
                ],
              ),

              SizedBox(height: _isLiveMode ? 12 : 26),

              // Huge Samsung-style timer: 00:35.8
              Directionality(
                textDirection: TextDirection.ltr,
                child: RichText(
                  text: TextSpan(
                    style: TextStyle(
                      fontSize: _isLiveMode ? 44 : 60,
                      fontWeight: FontWeight.w300,
                      letterSpacing: -1.5,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                    children: [
                      TextSpan(text: leadingPart, style: TextStyle(color: dim)),
                      TextSpan(text: activePart, style: TextStyle(color: fg)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 6),
              Text(
                _isLiveMode
                    ? (_modelReady
                        ? '● نسخ عربي حي أثناء الكلام (بدون إنترنت)'
                        : 'جارٍ تهيئة نموذج العربية المحلي…')
                    : _mode.arabicLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: _isLiveMode
                      ? (_modelReady
                          ? const Color(0xFF10B981)
                          : const Color(0xFFF59E0B))
                      : fg.withValues(alpha: 0.85),
                ),
              ),

              if (_isLiveMode) ...[
                const SizedBox(height: 12),
                // Real-time live Arabic transcript panel for Interview & Speech-to-Text!
                Expanded(
                  flex: 5,
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF1A1111)
                          : const Color(0xFFF8F6FA),
                      borderRadius: BorderRadius.circular(22),
                    ),
                    child: _liveSegments.isEmpty
                        ? Center(
                            child: Text(
                              'تحدث الآن باللغة العربية…\nسيظهر كلامك مكتوباً هنا مباشرة كل بضع ثوانٍ.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13.5,
                                height: 1.6,
                                color: muted,
                              ),
                            ),
                          )
                        : ListView.separated(
                            controller: _transcriptScroll,
                            itemCount: _liveSegments.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 10),
                            itemBuilder: (context, idx) {
                              final seg = _liveSegments[idx];
                              final color = _speakerAvatars[
                                  (seg.speakerId - 1) % _speakerAvatars.length];
                              return Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (_mode == RecordingMode.interview)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 3),
                                      child: Row(
                                        children: [
                                          CircleAvatar(
                                            radius: 9,
                                            backgroundColor: color,
                                            child: const Icon(
                                              Icons.person_rounded,
                                              size: 11,
                                              color: Colors.white,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            seg.speakerName,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                              color: color,
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            seg.formattedStart,
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: muted,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  Text(
                                    seg.text,
                                    style: TextStyle(
                                      fontSize: 15,
                                      height: 1.5,
                                      color: fg,
                                    ),
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 105,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: LiveWaveformPainter(
                      samples: _ampHistory,
                      phase: _phase,
                      isDark: isDark,
                      isActive: _isRecording && !_isPaused,
                    ),
                  ),
                ),
              ] else ...[
                const SizedBox(height: 4),
                Text(
                  _bookmarks.isEmpty
                      ? 'الحد الأقصى 03:00:00 • حفظ آمن بالخلفية'
                      : 'العلامات المضافة: ${_bookmarks.length}',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
                const Spacer(),
                SizedBox(
                  height: 245,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: LiveWaveformPainter(
                      samples: _ampHistory,
                      phase: _phase,
                      isDark: isDark,
                      isActive: _isRecording && !_isPaused,
                    ),
                  ),
                ),
                const Spacer(),
              ],

              const SizedBox(height: 12),

              // Bottom 3 minimalist Samsung buttons
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    onPressed: () {
                      if (!_isRecording) return;
                      setState(() {
                        _bookmarks.add(
                          BookmarkEntry(
                            timeMs: _elapsedMs,
                            quote: 'علامة مرجعية عند ${formatShortMs(_elapsedMs)}',
                          ),
                        );
                      });
                    },
                    icon: Icon(Icons.bookmark_add_outlined, color: fg, size: 26),
                  ),
                  GestureDetector(
                    onTap: _startOrTogglePause,
                    child: Container(
                      width: 72,
                      height: 72,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _isRecording && !_isPaused
                            ? controlBg
                            : const Color(0xFFEA3A2E),
                        boxShadow: isDark
                            ? null
                            : [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.08),
                                  blurRadius: 16,
                                  offset: const Offset(0, 4),
                                ),
                              ],
                      ),
                      child: Icon(
                        _isRecording && !_isPaused
                            ? Icons.pause_rounded
                            : Icons.fiber_manual_record_rounded,
                        color: _isRecording && !_isPaused ? fg : Colors.white,
                        size: 34,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: _finishRecording,
                    icon: Icon(Icons.stop_rounded, color: fg, size: 28),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
