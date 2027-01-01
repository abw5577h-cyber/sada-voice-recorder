import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';
import '../services/native_audio_bridge.dart';

/// Matches Samsung Voice Recorder One UI "All recordings" screen (Screenshot 5):
/// - Soft off-white background (#F7F5F7) / warm dark (#0E0909)
/// - Top bar: Hamburger menu, bold title, Search toggle, 3-dot overflow menu
/// - Pure white rounded cards (radius 24) grouped by اليوم / هذا الأسبوع
/// - Pastel circular play icon on trailing edge with duration directly underneath
/// - Dotted horizontal divider + summary snippet + dot-separated keyword tags
/// - Centered floating red circular microphone button at bottom
class RecordingsListScreen extends StatefulWidget {
  final List<RecordingItem> recordings;
  final WhisperEngineStatus engineStatus;
  final bool isDark;
  final ValueChanged<RecordingItem> onOpenRecording;
  final VoidCallback onStartNewRecording;
  final VoidCallback onImportAudio;
  final VoidCallback onOpenModels;
  final VoidCallback onToggleTheme;
  final ValueChanged<String> onDeleteRecording;

  const RecordingsListScreen({
    super.key,
    required this.recordings,
    required this.engineStatus,
    required this.isDark,
    required this.onOpenRecording,
    required this.onStartNewRecording,
    required this.onImportAudio,
    required this.onOpenModels,
    required this.onToggleTheme,
    required this.onDeleteRecording,
  });

  @override
  State<RecordingsListScreen> createState() => _RecordingsListScreenState();
}

class _RecordingsListScreenState extends State<RecordingsListScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  bool _searching = false;
  String _query = '';

  @override
  Widget build(BuildContext context) {
    final isDark = widget.isDark;
    final bg = isDark ? const Color(0xFF0E0909) : const Color(0xFFF6F4F7);
    final cardBg = isDark ? const Color(0xFF1A1212) : Colors.white;
    final fg = isDark ? const Color(0xFFF7F3F3) : const Color(0xFF141417);
    final muted = isDark ? const Color(0xFFA89C9C) : const Color(0xFF7B7A82);

    final q = _query.trim().toLowerCase();
    final filtered = widget.recordings.where((r) {
      if (q.isEmpty) return true;
      return r.title.toLowerCase().contains(q) ||
          r.previewSnippet.toLowerCase().contains(q) ||
          r.fullTranscriptText.toLowerCase().contains(q);
    }).toList();

    final groups = <String>[];
    for (final item in filtered) {
      if (!groups.contains(item.groupLabel)) {
        groups.add(item.groupLabel);
      }
    }

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: bg,
      drawer: Drawer(
        backgroundColor: cardBg,
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                child: Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFF3A30), Color(0xFFD6191D)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: const Icon(Icons.graphic_eq_rounded,
                          color: Colors.white, size: 26),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'صدى — مسجل الصوت',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
                          Text(
                            'بدون إنترنت 100% • مجاني',
                            style: TextStyle(
                              fontSize: 12,
                              color: const Color(0xFF10B981),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              ListTile(
                leading: Icon(Icons.memory_rounded, color: fg),
                title: Text('نماذج النسخ بدون إنترنت',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  widget.engineStatus.isReadyToTranscribe
                      ? 'جاهز ✓ (${widget.engineStatus.loadedModelPath!.split('/').last})'
                      : 'استيراد ggml-*.bin للنسخ السريع',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
                onTap: () {
                  Navigator.pop(context);
                  widget.onOpenModels();
                },
              ),
              ListTile(
                leading: Icon(Icons.file_upload_outlined, color: fg),
                title: Text('استيراد مقطع صوتي (حتى 3 ساعات)',
                    style: TextStyle(color: fg)),
                subtitle: Text('MP3 / M4A / WAV / AAC',
                    style: TextStyle(fontSize: 12, color: muted)),
                onTap: () {
                  Navigator.pop(context);
                  widget.onImportAudio();
                },
              ),
              SwitchListTile(
                secondary: Icon(
                  isDark ? Icons.dark_mode_rounded : Icons.light_mode_rounded,
                  color: fg,
                ),
                title: Text('الوضع الداكن', style: TextStyle(color: fg)),
                value: isDark,
                activeThumbColor: const Color(0xFFEA3A2E),
                onChanged: (_) => widget.onToggleTheme(),
              ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'دعم تسجيل متواصل حتى 3 ساعات (AAC-LC 48k ≈ 65 MB)\nصفر صلاحية إنترنت لحماية خصوصيتك.',
                  style: TextStyle(fontSize: 12, color: muted, height: 1.5),
                ),
              ),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                // Top One UI Bar: ≡ All recordings   🔍  ⋮
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 10, 8, 6),
                  child: Row(
                    children: [
                      IconButton(
                        onPressed: () => _scaffoldKey.currentState?.openDrawer(),
                        icon: Icon(Icons.menu_rounded, color: fg, size: 26),
                      ),
                      if (_searching)
                        Expanded(
                          child: TextField(
                            autofocus: true,
                            onChanged: (v) => setState(() => _query = v),
                            style: TextStyle(color: fg, fontSize: 16),
                            decoration: InputDecoration(
                              hintText: 'ابحث في التسجيلات أو النصوص...',
                              hintStyle: TextStyle(color: muted),
                              border: InputBorder.none,
                            ),
                          ),
                        )
                      else
                        Expanded(
                          child: Text(
                            'كل التسجيلات',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: fg,
                            ),
                          ),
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
                          size: 25,
                        ),
                      ),
                      PopupMenuButton<String>(
                        icon: Icon(Icons.more_vert_rounded, color: fg),
                        onSelected: (value) {
                          if (value == 'import') widget.onImportAudio();
                          if (value == 'models') widget.onOpenModels();
                          if (value == 'theme') widget.onToggleTheme();
                        },
                        itemBuilder: (context) => [
                          const PopupMenuItem(
                            value: 'import',
                            child: Text('استيراد مقطع صوتي (3 ساعات)'),
                          ),
                          const PopupMenuItem(
                            value: 'models',
                            child: Text('النماذج المحلية (whisper.cpp)'),
                          ),
                          PopupMenuItem(
                            value: 'theme',
                            child: Text(isDark ? 'المظهر الفاتح' : 'المظهر الداكن'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

                // Grouped pure-white cards matching Screenshot 5
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Text(
                            'لا توجد تسجيلات مطابقة للبحث',
                            style: TextStyle(color: muted, fontSize: 14),
                          ),
                        )
                      : ListView(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 110),
                          children: [
                            for (final group in groups) ...[
                              Padding(
                                padding: const EdgeInsets.fromLTRB(8, 12, 8, 10),
                                child: Text(
                                  group,
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w600,
                                    color: fg,
                                  ),
                                ),
                              ),
                              ...filtered
                                  .where((r) => r.groupLabel == group)
                                  .map(
                                    (rec) => Padding(
                                      padding: const EdgeInsets.only(bottom: 12),
                                      child: _SamsungRecordingCard(
                                        item: rec,
                                        isDark: isDark,
                                        cardBg: cardBg,
                                        fg: fg,
                                        muted: muted,
                                        onTap: () => widget.onOpenRecording(rec),
                                        onDelete: () =>
                                            widget.onDeleteRecording(rec.id),
                                      ),
                                    ),
                                  ),
                            ],
                          ],
                        ),
                ),
              ],
            ),

            // Soft bottom fade behind red mic FAB (just like Screenshot 5)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: 110,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [bg.withValues(alpha: 0.0), bg.withValues(alpha: 0.94)],
                    ),
                  ),
                ),
              ),
            ),

            // Iconic centered red floating microphone button
            Positioned(
              bottom: 24,
              left: 0,
              right: 0,
              child: Center(
                child: GestureDetector(
                  onTap: widget.onStartNewRecording,
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFF03A2E),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(0xFFF03A2E).withValues(alpha: 0.36),
                          blurRadius: 18,
                          offset: const Offset(0, 7),
                        ),
                      ],
                    ),
                    child: const Icon(Icons.mic_rounded,
                        color: Colors.white, size: 32),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SamsungRecordingCard extends StatelessWidget {
  final RecordingItem item;
  final bool isDark;
  final Color cardBg;
  final Color fg;
  final Color muted;
  final VoidCallback onTap;
  final VoidCallback onDelete;

  const _SamsungRecordingCard({
    required this.item,
    required this.isDark,
    required this.cardBg,
    required this.fg,
    required this.muted,
    required this.onTap,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    // Pastel play button colors matching Screenshot 5 (pink-red, soft blue, soft green)
    final (Color playBg, Color playFg) = switch (item.mode) {
      RecordingMode.standard => (
          isDark ? const Color(0xFF3E1D21) : const Color(0xFFFBE6E8),
          const Color(0xFFCF2E3B),
        ),
      RecordingMode.interview => (
          isDark ? const Color(0xFF1A2A44) : const Color(0xFFE4EEFD),
          const Color(0xFF2D6ADF),
        ),
      RecordingMode.speechToText => (
          isDark ? const Color(0xFF183424) : const Color(0xFFE3F5EA),
          const Color(0xFF1C9250),
        ),
    };

    final keywords = item.summary?.keywords ?? const <String>[];
    final hasSnippet =
        item.segments.isNotEmpty || (item.summary?.executiveBullets.isNotEmpty ?? false);

    return Material(
      color: cardBg,
      borderRadius: BorderRadius.circular(24),
      elevation: isDark ? 0 : 0.6,
      shadowColor: Colors.black.withValues(alpha: 0.08),
      child: InkWell(
        onTap: onTap,
        onLongPress: () async {
          final ok = await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('حذف التسجيل؟'),
              content: Text(
                'سيتم حذف «${item.title}» وملفه الصوتي نهائياً من الهاتف.',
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
          if (ok == true) onDelete();
        },
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 15),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                            color: fg,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          item.dateLabel,
                          style: TextStyle(fontSize: 12.5, color: muted),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: playBg,
                          shape: BoxShape.circle,
                        ),
                        child: Icon(
                          Icons.play_arrow_rounded,
                          size: 20,
                          color: playFg,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        formatShortMs(item.durationMs),
                        style: TextStyle(
                          fontSize: 12,
                          color: muted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(width: 4),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    icon: Icon(Icons.more_vert_rounded, color: muted, size: 20),
                    onSelected: (v) async {
                      if (v == 'open') onTap();
                      if (v == 'delete') {
                        final ok = await showDialog<bool>(
                          context: context,
                          builder: (ctx) => AlertDialog(
                            title: const Text('حذف التسجيل؟'),
                            content: Text(
                              'سيتم حذف «${item.title}» وملفه الصوتي نهائياً من الهاتف.',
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
                        if (ok == true) onDelete();
                      }
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'open', child: Text('تشغيل وعرض النص')),
                      PopupMenuItem(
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
              if (hasSnippet) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: CustomPaint(
                    size: const Size(double.infinity, 1),
                    painter: _DottedDividerPainter(
                      color: isDark
                          ? Colors.white.withValues(alpha: 0.14)
                          : Colors.black.withValues(alpha: 0.10),
                    ),
                  ),
                ),
                Text(
                  item.previewSnippet,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.4,
                    color: fg.withValues(alpha: 0.90),
                  ),
                ),
                if (keywords.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    keywords.take(5).join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: muted),
                  ),
                ],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DottedDividerPainter extends CustomPainter {
  final Color color;
  const _DottedDividerPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.2
      ..strokeCap = StrokeCap.round;
    const gap = 5.0;
    for (double x = 0; x < size.width; x += gap) {
      canvas.drawCircle(Offset(x, 0.5), 0.75, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _DottedDividerPainter old) => old.color != color;
}
