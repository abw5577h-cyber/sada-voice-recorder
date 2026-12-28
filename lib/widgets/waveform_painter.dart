import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// Signature mirrored coral-red live audio waveform matching both the Light
/// and Dark recording screens of Samsung Voice Recorder (Screenshot 1).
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
    const barCount = 86;
    final gap = size.width / barCount;
    final activeScale = isActive ? 1.0 : 0.24;

    // Soft glowing envelope behind bars (mirrors Samsung Voice Recorder glow).
    final envelopePath = Path()..moveTo(0, midY);
    for (var i = 0; i <= barCount; i++) {
      final x = (i / barCount) * size.width;
      final env = pow(sin((i / barCount) * pi), 0.9).toDouble();
      final amp = _sampleAt(i, barCount);
      final h = (6 + amp * (size.height * 0.44)) * env * activeScale;
      envelopePath.lineTo(x, midY - h);
    }
    for (var i = barCount; i >= 0; i--) {
      final x = (i / barCount) * size.width;
      final env = pow(sin((i / barCount) * pi), 0.9).toDouble();
      final amp = _sampleAt(i, barCount);
      final h = (6 + amp * (size.height * 0.44)) * env * activeScale;
      envelopePath.lineTo(x, midY + h);
    }
    envelopePath.close();

    final glowColor = isDark
        ? const Color(0xFFD94A4D).withValues(alpha: 0.34)
        : const Color(0xFFFF686B).withValues(alpha: 0.20);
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

    // Fine vertical mirrored bars
    final barPaint = Paint()
      ..color = isDark
          ? const Color(0xFFFF7A7C).withValues(alpha: 0.78)
          : const Color(0xFFEA4C50).withValues(alpha: 0.68)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;

    for (var i = 1; i < barCount; i++) {
      final x = i * gap;
      final env = pow(sin((i / barCount) * pi), 0.72).toDouble();
      final amp = _sampleAt(i, barCount);
      final h = (3 + amp * (size.height * 0.38)) * env * activeScale;
      canvas.drawLine(Offset(x, midY - h), Offset(x, midY + h), barPaint);
    }
  }

  double _sampleAt(int index, int barCount) {
    if (samples.isNotEmpty) {
      final mapped = ((index / barCount) * samples.length)
          .floor()
          .clamp(0, samples.length - 1);
      final s = samples[mapped].clamp(0.05, 1.0);
      final harmonic =
          (sin(index * 0.55 + phase) * 0.5 + 0.5) * 0.28 + s * 0.72;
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

/// Hairline red-coral mirrored waveform scrubber matching Screenshot 4,
/// with crisp center playhead line and bookmark markers.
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
    const bars = 96;
    final step = size.width / bars;
    final midY = size.height / 2;

    for (var i = 0; i < bars; i++) {
      final x = i * step + step * 0.5;
      // Map bars smoothly across a scrolling window centered on progress.
      final worldPos = progress + ((i - bars / 2) / (bars * 1.15));
      final inRange = worldPos >= 0.0 && worldPos <= 1.0;
      if (!inRange) {
        final dotPaint = Paint()
          ..color = const Color(0xFFE55356).withValues(alpha: 0.25);
        canvas.drawCircle(Offset(x, midY), 1.0, dotPaint);
        continue;
      }

      final amp = (sin(worldPos * 68) * 0.48 + cos(worldPos * 29) * 0.36 + 0.16)
          .abs()
          .clamp(0.10, 1.0);
      final envelope = 0.25 + 0.75 * sin(worldPos * 19).abs();
      final h = amp * envelope * (size.height * 0.42);
      final distFromCenter = (i - bars / 2).abs() / (bars / 2);
      final alpha = (1.0 - distFromCenter * 0.62).clamp(0.24, 1.0);

      final paint = Paint()
        ..color = const Color(0xFFD9303E).withValues(alpha: alpha)
        ..strokeWidth = 1.6
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(x, midY - h), Offset(x, midY + h), paint);
    }

    // Bookmark dot pins on timeline
    final pinPaint = Paint()..color = const Color(0xFF2D6ADF);
    for (final bf in bookmarkFractions) {
      final offset = ((bf - progress) * (bars * 1.15)) + bars / 2;
      if (offset >= 2 && offset <= bars - 2) {
        canvas.drawCircle(Offset(offset * step, 6), 3.0, pinPaint);
      }
    }

    // Crisp center vertical red playhead (Screenshot 4!)
    final playhead = Paint()
      ..color = const Color(0xFFD9303E)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(size.width / 2, 4),
      Offset(size.width / 2, size.height - 4),
      playhead,
    );
  }

  @override
  bool shouldRepaint(covariant ScrubberWaveformPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.isDark != isDark ||
      oldDelegate.bookmarkFractions != bookmarkFractions;
}
