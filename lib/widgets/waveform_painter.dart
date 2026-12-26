import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// Signature mirrored coral-red live audio waveform matching both the Light
/// and Dark recording screens of Samsung Voice Recorder.
class LiveWaveformPainter extends CustomPainter {
  final List<double> samples;
  final double phase;
  final bool isDark;
  final bool isActive;

  const LiveWaveformPainter({
    required this.samples,
    required this.phase,
    required this.isDark,
    required this.isActive,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height / 2;
    const barCount = 64;
    final gap = size.width / barCount;
    final activeScale = isActive ? 1.0 : 0.25;

    // Soft vertical glow envelope behind the bars.
    final envelopePath = Path()..moveTo(0, midY);
    for (var i = 0; i <= barCount; i++) {
      final x = (i / barCount) * size.width;
      final env = sin((i / barCount) * pi);
      final amp = _sampleAt(i, barCount);
      final h = (8 + amp * (size.height * 0.42)) * env * activeScale;
      envelopePath.lineTo(x, midY - h);
    }
    for (var i = barCount; i >= 0; i--) {
      final x = (i / barCount) * size.width;
      final env = sin((i / barCount) * pi);
      final amp = _sampleAt(i, barCount);
      final h = (8 + amp * (size.height * 0.42)) * env * activeScale;
      envelopePath.lineTo(x, midY + h);
    }
    envelopePath.close();

    final glowColor = isDark
        ? const Color(0xFFF05255).withValues(alpha: 0.30)
        : const Color(0xFFE8282B).withValues(alpha: 0.16);
    final glowPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          glowColor.withValues(alpha: 0.0),
          glowColor,
          glowColor.withValues(alpha: 0.0),
        ],
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height));
    canvas.drawPath(envelopePath, glowPaint);

    // Crisp mirrored vertical bars.
    final barPaint = Paint()
      ..color = isDark
          ? const Color(0xFFFF7A7C).withValues(alpha: 0.80)
          : const Color(0xFFE8282B).withValues(alpha: 0.72)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;

    for (var i = 1; i < barCount; i++) {
      final x = i * gap;
      final env = pow(sin((i / barCount) * pi), 0.72).toDouble();
      final amp = _sampleAt(i, barCount);
      final h = (4 + amp * (size.height * 0.36)) * env * activeScale;
      canvas.drawLine(Offset(x, midY - h), Offset(x, midY + h), barPaint);
    }

    // Center red playhead line.
    final linePaint = Paint()
      ..color = const Color(0xFFE8282B)
      ..strokeWidth = 1.6;
    canvas.drawLine(
      Offset(size.width / 2, midY - size.height * 0.39),
      Offset(size.width / 2, midY + size.height * 0.39),
      linePaint,
    );
  }

  double _sampleAt(int index, int barCount) {
    if (samples.isNotEmpty) {
      final mapped = ((index / barCount) * samples.length)
          .floor()
          .clamp(0, samples.length - 1);
      final s = samples[mapped].clamp(0.05, 1.0);
      final harmonic =
          (sin(index * 0.55 + phase) * 0.5 + 0.5) * 0.25 + s * 0.75;
      return harmonic.clamp(0.05, 1.0);
    }
    return (sin(index * 0.58 + phase) * 0.55 +
            cos(index * 0.26 - phase * 0.7) * 0.45)
        .abs()
        .clamp(0.06, 1.0);
  }

  @override
  bool shouldRepaint(covariant LiveWaveformPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.isDark != isDark ||
      oldDelegate.isActive != isActive ||
      oldDelegate.samples != samples;
}

/// Interactive waveform scrubber with bookmark pins for playback view.
class ScrubberWaveformPainter extends CustomPainter {
  final double progress;
  final List<double> bookmarkFractions;
  final bool isDark;

  const ScrubberWaveformPainter({
    required this.progress,
    required this.bookmarkFractions,
    required this.isDark,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const bars = 60;
    final step = size.width / bars;
    final midY = size.height / 2;

    for (var i = 0; i < bars; i++) {
      final frac = i / bars;
      final amp = (sin(i * 0.55) * cos(i * 0.19)).abs().clamp(0.18, 1.0);
      final h = amp * (size.height * 0.38);
      // RTL: right side represents start (0.0).
      final x = size.width - (i + 0.5) * step;
      final passed = frac <= progress;
      final paint = Paint()
        ..color = passed
            ? const Color(0xFFE8282B)
            : (isDark ? Colors.white24 : Colors.black26)
        ..strokeWidth = 2.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, midY - h), Offset(x, midY + h), paint);
    }

    // Bookmark pins
    final pinPaint = Paint()..color = const Color(0xFFF59E0B);
    for (final bf in bookmarkFractions) {
      final x = size.width - (bf.clamp(0.02, 0.98) * size.width);
      canvas.drawCircle(Offset(x, 6), 3.5, pinPaint);
    }
  }

  @override
  bool shouldRepaint(covariant ScrubberWaveformPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.isDark != isDark;
}
