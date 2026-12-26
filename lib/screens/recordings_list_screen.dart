import 'package:material_ui/material_ui.dart';

import '../models/recording.dart';

class RecordingsListScreen extends StatefulWidget {
  final List<RecordingItem> recordings;
  final void Function(RecordingItem) onOpenRecording;
  final VoidCallback onStartNewRecording;
  final VoidCallback onImportAudio;

  const RecordingsListScreen({
    super.key,
    required this.recordings,
    required this.onOpenRecording,
    required this.onStartNewRecording,
    required this.onImportAudio,
  });

  @override
  State<RecordingsListScreen> createState() => _RecordingsListScreenState();
}

class _RecordingsListScreenState extends State<RecordingsListScreen> {
  String _query = '';
  RecordingMode? _filterMode;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final filtered = widget.recordings.where((r) {
      final matchMode = _filterMode == null || r.mode == _filterMode;
      final q = _query.trim().toLowerCase();
      final matchQuery = q.isEmpty ||
          r.title.toLowerCase().contains(q) ||
          r.fullTranscriptText.toLowerCase().contains(q);
      return matchMode && matchQuery;
    }).toList();

    final groups = <String>[];
    for (final item in filtered) {
      if (!groups.contains(item.groupLabel)) {
        groups.add(item.groupLabel);
      }
    }

    return Stack(
      children: [
        CustomScrollView(
          slivers: [
            SliverAppBar(
              floating: true,
              title: const Text(
                'كل التسجيلات',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
              actions: [
                IconButton(
                  tooltip: 'استيراد مقطع صوتي (حتى 3 ساعات)',
                  onPressed: widget.onImportAudio,
                  icon: const Icon(Icons.file_upload_outlined),
                ),
                Padding(
                  padding: const EdgeInsetsDirectional.only(end: 12),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Text(
                        'بدون إنترنت',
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
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  children: [
                    TextField(
                      onChanged: (v) => setState(() => _query = v),
                      decoration: InputDecoration(
                        hintText: 'ابحث في التسجيلات أو النصوص المنسوخة...',
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        fillColor: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                        contentPadding: const EdgeInsets.symmetric(vertical: 10),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(18),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    SizedBox(
                      height: 36,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        children: [
                          _buildChip('الكل', _filterMode == null, () {
                            setState(() => _filterMode = null);
                          }),
                          const SizedBox(width: 8),
                          ...RecordingMode.values.map(
                            (m) => Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: _buildChip(
                                m.arabicLabel,
                                _filterMode == m,
                                () => setState(() => _filterMode = m),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                ),
              ),
            ),
            for (final g in groups) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                  child: Text(
                    g,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                sliver: SliverList.separated(
                  itemCount:
                      filtered.where((item) => item.groupLabel == g).length,
                  separatorBuilder: (_, _) => const SizedBox(height: 10),
                  itemBuilder: (context, index) {
                    final groupItems = filtered
                        .where((item) => item.groupLabel == g)
                        .toList();
                    final item = groupItems[index];
                    return _RecordingCard(
                      item: item,
                      onTap: () => widget.onOpenRecording(item),
                    );
                  },
                ),
              ),
            ],
            const SliverToBoxAdapter(child: SizedBox(height: 96)),
          ],
        ),
        Positioned(
          bottom: 18,
          left: 0,
          right: 0,
          child: Center(
            child: GestureDetector(
              onTap: widget.onStartNewRecording,
              child: Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFF3B3E), Color(0xFFC91418)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: const Color(0xFFE8282B).withValues(alpha: 0.35),
                      blurRadius: 16,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: const Icon(Icons.mic, color: Colors.white, size: 30),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildChip(String label, bool selected, VoidCallback onTap) {
    return ChoiceChip(
      label: Text(label),
      selected: selected,
      onSelected: (_) => onTap(),
      selectedColor: const Color(0xFFE8282B),
      labelStyle: TextStyle(
        color: selected ? Colors.white : null,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
        fontSize: 12,
      ),
      side: BorderSide.none,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    );
  }
}

class _RecordingCard extends StatelessWidget {
  final RecordingItem item;
  final VoidCallback onTap;

  const _RecordingCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: cs.surface,
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.45)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${item.dateLabel} • ${item.sizeMb.toStringAsFixed(1)} MB',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Text(
                    formatMs(item.durationMs),
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFFE8282B),
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    width: 30,
                    height: 30,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFFE8282B).withValues(alpha: 0.14),
                    ),
                    child: const Icon(
                      Icons.play_arrow_rounded,
                      size: 18,
                      color: Color(0xFFE8282B),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                item.previewSnippet,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.45,
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  _metaPill(context, item.mode.arabicLabel),
                  if (item.bookmarksMs.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    _metaPill(context, '🔖 ${item.bookmarksMs.length}'),
                  ],
                  const Spacer(),
                  Text(
                    item.isTranscribed
                        ? '✓ منسوخ (${item.speedLabel})'
                        : '⏳ جاهز للنسخ السريع',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: item.isTranscribed
                          ? const Color(0xFF10B981)
                          : const Color(0xFFF59E0B),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _metaPill(BuildContext context, String text) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(text, style: const TextStyle(fontSize: 12)),
    );
  }
}
