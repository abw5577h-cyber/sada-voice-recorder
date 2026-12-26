import 'package:material_ui/material_ui.dart';

import '../services/model_manager.dart';

class ModelsScreen extends StatelessWidget {
  final String activeModelId;
  final ValueChanged<String> onSelectModel;

  const ModelsScreen({
    super.key,
    required this.activeModelId,
    required this.onSelectModel,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = ModelManager.byId(activeModelId);
    final est3HrSize = ModelManager.estimateAudioMb(180);
    final est3HrTrans = ModelManager.estimateTranscribeMinutes(
      durationMinutes: 180,
      model: active,
      cpuFactor: 1.15,
    );

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'النماذج المحلية (مجانية 100%)',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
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
                const Text(
                  'تقدير الأداء لمقطع 3 ساعات كاملة',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    _stat(context, 'حجم الصوت (AAC)', '${est3HrSize.toStringAsFixed(1)} MB'),
                    const SizedBox(width: 8),
                    _stat(context, 'وقت النسخ المتوقع', '~${est3HrTrans.toStringAsFixed(1)} د'),
                    const SizedBox(width: 8),
                    _stat(context, 'التلخيص الفوري', '< 1 ث'),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ...ModelManager.catalog.map((m) {
            final isSelected = activeModelId == m.id;
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: isSelected
                        ? const Color(0xFFE8282B)
                        : cs.outlineVariant.withValues(alpha: 0.45),
                  ),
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
                                m.name,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                '${m.family} • ${m.languages}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (!m.isSummarizer)
                          FilledButton(
                            onPressed: () => onSelectModel(m.id),
                            style: FilledButton.styleFrom(
                              backgroundColor: isSelected
                                  ? const Color(0xFFE8282B)
                                  : cs.surfaceContainerHighest,
                              foregroundColor:
                                  isSelected ? Colors.white : cs.onSurface,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                            ),
                            child: Text(isSelected ? 'مُفعّل ✓' : 'اختيار'),
                          )
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: cs.surfaceContainerHighest,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: const Text('اختياري', style: TextStyle(fontSize: 12)),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Text(
                      m.description,
                      style: TextStyle(
                        fontSize: 12,
                        color: cs.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      children: [
                        Text('📦 ${m.sizeMb} MB', style: const TextStyle(fontSize: 12)),
                        Text('🧠 ${m.ramMb} MB RAM', style: const TextStyle(fontSize: 12)),
                        Text('📄 ${m.expectedFileName}',
                            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                      ],
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _stat(BuildContext context, String label, String value) {
    final cs = Theme.of(context).colorScheme;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
            const SizedBox(height: 2),
            Text(
              value,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
