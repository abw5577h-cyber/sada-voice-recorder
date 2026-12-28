import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/native_audio_bridge.dart';
import '../widgets/waveform_painter.dart';

/// Matches Samsung Voice Recorder full-screen Light & Dark Recording screen (Screenshot 1):
/// - Clean back arrow + minimal theme toggle + mode selector pill
/// - Huge ultra-thin timer with dimmed leading zeros (00:35.8)
/// - Wide glowing mirrored coral-red vertical waveform
/// - Minimal 3-button bottom bar: Bookmark+, Pause/Resume circle, Stop square
class RecordScreen extends StatefulWidget {
  final NativeAudioBridge bridge;
  final bool isDark;
  final VoidCallback onToggleTheme;
  final VoidCallback onBack;
  final void Function(RecordingItem saved) onRecordingSaved;

  const RecordScreen({
    super.key,
    required this.bridge,
    required this.isDark,
    required this.onToggleTheme,
    required this.onBack,
    required this.onRecordingSaved,
  });

  @override
  State<RecordScreen> createState() => _RecordScreenState();
}

class _RecordScreenState extends State<RecordScreen> {
  RecordingMode _mode = RecordingMode.standard;
  bool _isRecording = false;
  bool _isPaused = false;
  bool _usingNativeRecorder = false;
  int _elapsedMs = 0;
  String? _activeFilePath;
  final List<BookmarkEntry> _bookmarks = [];
  final List<double> _ampHistory = List<double>.filled(54, 0.08, growable: true);

  Timer? _uiTimer;
  StreamSubscription<AmplitudeEvent>? _ampSub;
  double _phase = 0;

  @override
  void initState() {
    super.initState();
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

    // Auto-start immediately like Samsung Voice Recorder when user taps red mic button.
    WidgetsBinding.instance.addPostFrameCallback((_) => _startOrTogglePause());
  }

  void _pushAmp(double value) {
    _ampHistory.add(value);
    if (_ampHistory.length > 54) {
      _ampHistory.removeAt(0);
    }
  }

  Future<void> _startOrTogglePause() async {
    if (!_isRecording) {
      final hasPerm = await widget.bridge.requestPermissions();
      final storageDir = await widget.bridge.getStorageDir();
      if (hasPerm && storageDir != null) {
        final path = '$storageDir/sada_${DateTime.now().millisecondsSinceEpoch}.m4a';
        final started = await widget.bridge.startRecording(
          filePath: path,
          sampleRate: 16000,
          bitRate: 48000,
        );
        if (started && mounted) {
          setState(() {
            _isRecording = true;
            _isPaused = false;
            _usingNativeRecorder = true;
            _activeFilePath = path;
            _elapsedMs = 0;
            _bookmarks.clear();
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

    if (_usingNativeRecorder) {
      final result = await widget.bridge.stopRecording();
      if (result != null) {
        savedPath = result['filePath'] as String? ?? savedPath;
        finalDurationMs = (result['durationMs'] as num?)?.toInt() ?? finalDurationMs;
        sizeBytes = (result['sizeBytes'] as num?)?.toInt() ?? sizeBytes;
      }
    }

    final now = DateTime.now();
    final saved = RecordingItem(
      id: 'rec-${now.millisecondsSinceEpoch}',
      title: 'صوت ${now.year % 100}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}',
      groupLabel: 'اليوم',
      dateLabel:
          'اليوم ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
      filePath: savedPath,
      durationMs: max(1000, finalDurationMs),
      sizeBytes: max(1024, sizeBytes),
      mode: _mode,
      bookmarksMs: _bookmarks.map((b) => b.timeMs).toList(),
      bookmarks: List<BookmarkEntry>.from(_bookmarks),
      isTranscribed: false,
      speedLabel: '-',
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
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
          child: Column(
            children: [
              // Minimal top bar: Back arrow & Theme toggle
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton(
                    onPressed: widget.onBack,
                    icon: Icon(Icons.chevron_right_rounded, color: fg, size: 32),
                  ),
                  PopupMenuButton<RecordingMode>(
                    onSelected: (m) => setState(() => _mode = m),
                    child: Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: controlBg,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _mode.arabicLabel,
                            style: TextStyle(
                              fontSize: 12,
                              color: fg,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Icon(Icons.expand_more_rounded, size: 16, color: muted),
                        ],
                      ),
                    ),
                    itemBuilder: (_) => RecordingMode.values
                        .map(
                          (m) => PopupMenuItem(
                            value: m,
                            child: Text(m.arabicLabel),
                          ),
                        )
                        .toList(),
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

              const SizedBox(height: 28),

              // Huge Samsung-style timer with dimmed leading zeros: 00:35.8
              Directionality(
                textDirection: TextDirection.ltr,
                child: RichText(
                  text: TextSpan(
                    style: const TextStyle(
                      fontSize: 60,
                      fontWeight: FontWeight.w300,
                      letterSpacing: -1.5,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                    children: [
                      TextSpan(text: leadingPart, style: TextStyle(color: dim)),
                      TextSpan(text: activePart, style: TextStyle(color: fg)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _mode.arabicLabel,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: fg.withValues(alpha: 0.85),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                _bookmarks.isEmpty
                    ? 'الحد الأقصى 03:00:00 • حفظ آمن بالخلفية'
                    : 'العلامات المضافة: ${_bookmarks.length}',
                style: TextStyle(fontSize: 12, color: muted),
              ),

              const Spacer(),

              // Wide glowing mirrored red/coral waveform
              SizedBox(
                height: 250,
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

              // Bottom 3 minimalist Samsung buttons: Bookmark+, Pause circle, Stop square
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
                    icon: Icon(
                      Icons.bookmark_add_outlined,
                      color: fg,
                      size: 26,
                    ),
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
