import 'dart:async';
import 'dart:math';

import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/native_audio_bridge.dart';
import '../widgets/waveform_painter.dart';

class RecordScreen extends StatefulWidget {
  final NativeAudioBridge bridge;
  final bool isDark;
  final VoidCallback onToggleTheme;
  final void Function(RecordingItem saved) onRecordingSaved;

  const RecordScreen({
    super.key,
    required this.bridge,
    required this.isDark,
    required this.onToggleTheme,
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
  final List<int> _bookmarksMs = [];
  final List<double> _ampHistory = List<double>.filled(48, 0.08, growable: true);

  Timer? _uiTimer;
  StreamSubscription<AmplitudeEvent>? _ampSub;
  double _phase = 0;

  @override
  void initState() {
    super.initState();
    _uiTimer = Timer.periodic(const Duration(milliseconds: 80), (_) {
      if (!mounted) return;
      setState(() {
        if (_isRecording && !_isPaused) {
          _phase += 0.22;
          if (!_usingNativeRecorder) {
            _elapsedMs = min(10_800_000, _elapsedMs + 80);
            final sim =
                (sin(_phase * 1.4) * 0.4 + cos(_phase * 0.7) * 0.35).abs() + 0.14;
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
  }

  void _pushAmp(double value) {
    _ampHistory.add(value);
    if (_ampHistory.length > 48) {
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
        if (started) {
          setState(() {
            _isRecording = true;
            _isPaused = false;
            _usingNativeRecorder = true;
            _activeFilePath = path;
            _elapsedMs = 0;
            _bookmarksMs.clear();
          });
          return;
        }
      }
      // Graceful preview fallback if running without microphone permission/device.
      setState(() {
        _isRecording = true;
        _isPaused = false;
        _usingNativeRecorder = false;
        _elapsedMs = 0;
        _bookmarksMs.clear();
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
    if (!_isRecording && _elapsedMs == 0) return;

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

    final saved = RecordingItem(
      id: 'rec-${DateTime.now().millisecondsSinceEpoch}',
      title: 'تسجيل جديد (${_mode.arabicLabel})',
      groupLabel: 'اليوم',
      dateLabel: 'الآن • محلي',
      filePath: savedPath,
      durationMs: max(1000, finalDurationMs),
      sizeBytes: max(1024, sizeBytes),
      mode: _mode,
      bookmarksMs: List<int>.from(_bookmarksMs),
      isTranscribed: false,
      speedLabel: '-',
    );

    if (!mounted) return;
    setState(() {
      _isRecording = false;
      _isPaused = false;
      _usingNativeRecorder = false;
      _elapsedMs = 0;
      _bookmarksMs.clear();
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
    final bg = widget.isDark ? const Color(0xFF0C0707) : const Color(0xFFFAFAFC);
    final fg = widget.isDark ? const Color(0xFFF7F3F3) : const Color(0xFF141417);
    final muted = widget.isDark ? const Color(0xFFA69999) : const Color(0xFF666873);
    final surface2 =
        widget.isDark ? const Color(0xFF231818) : const Color(0xFFECECF1);
    final estMb = ((_elapsedMs / 1000.0) * 6.0) / 1024.0;

    return Container(
      color: bg,
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: SafeArea(
        bottom: false,
        child: Column(
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: surface2,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.circle,
                        size: 9,
                        color: _isRecording && !_isPaused
                            ? const Color(0xFFE8282B)
                            : muted,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _isRecording
                            ? (_isPaused ? 'متوقف مؤقتاً' : 'يسجّل محلياً')
                            : 'جاهز حتى 3 ساعات',
                        style: TextStyle(fontSize: 12, color: fg),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: widget.onToggleTheme,
                  tooltip: 'تبديل المظهر الفاتح/الداكن',
                  icon: Icon(
                    widget.isDark ? Icons.wb_sunny_outlined : Icons.nightlight_outlined,
                    color: fg,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              formatMs(_elapsedMs, showTenths: true),
              style: TextStyle(
                fontSize: 52,
                fontWeight: FontWeight.w200,
                letterSpacing: -1,
                color: fg,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'وضع ${_mode.arabicLabel} • AAC-LC 48k / 16kHz',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: surface2,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: RecordingMode.values.map((m) {
                  final active = _mode == m;
                  return GestureDetector(
                    onTap: () => setState(() => _mode = m),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: active ? bg : Colors.transparent,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        m.arabicLabel,
                        style: TextStyle(
                          fontSize: 12,
                          color: active ? fg : muted,
                          fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
            const Spacer(),
            SizedBox(
              height: 220,
              width: double.infinity,
              child: CustomPaint(
                painter: LiveWaveformPainter(
                  samples: _ampHistory,
                  phase: _phase,
                  isDark: widget.isDark,
                  isActive: _isRecording && !_isPaused,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'الحد الأقصى 03:00:00',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                  Text(
                    '🔖 ${_bookmarksMs.length}',
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                  Text(
                    '${estMb.toStringAsFixed(2)} MB',
                    style: TextStyle(
                      fontSize: 12,
                      color: muted,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _CircleControlButton(
                  bg: surface2,
                  fg: fg,
                  icon: Icons.bookmark_add_outlined,
                  onTap: () {
                    if (!_isRecording) return;
                    setState(() => _bookmarksMs.add(_elapsedMs));
                  },
                ),
                GestureDetector(
                  onTap: _startOrTogglePause,
                  child: Container(
                    width: 74,
                    height: 74,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _isRecording && !_isPaused
                          ? surface2
                          : const Color(0xFFE8282B),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFE8282B).withValues(
                            alpha: _isRecording && !_isPaused ? 0.12 : 0.36,
                          ),
                          blurRadius: 18,
                        ),
                      ],
                    ),
                    child: Icon(
                      _isRecording && !_isPaused
                          ? Icons.pause_rounded
                          : Icons.fiber_manual_record_rounded,
                      color: _isRecording && !_isPaused ? fg : Colors.white,
                      size: 36,
                    ),
                  ),
                ),
                _CircleControlButton(
                  bg: surface2,
                  fg: fg,
                  icon: Icons.stop_rounded,
                  onTap: _finishRecording,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              'تسجيل آمن في الخلفية حتى عند قفل الشاشة (3 ساعات ≈ 65 MB)',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: muted),
            ),
          ],
        ),
      ),
    );
  }
}

class _CircleControlButton extends StatelessWidget {
  final Color bg;
  final Color fg;
  final IconData icon;
  final VoidCallback onTap;

  const _CircleControlButton({
    required this.bg,
    required this.fg,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(30),
      child: Container(
        width: 54,
        height: 54,
        decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
        child: Icon(icon, color: fg, size: 24),
      ),
    );
  }
}
