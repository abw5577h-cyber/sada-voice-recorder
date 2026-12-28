import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../services/model_manager.dart';
import '../services/native_audio_bridge.dart';

class ModelsScreen extends StatefulWidget {
  final NativeAudioBridge bridge;
  final String activeModelId;
  final WhisperEngineStatus engineStatus;
  final String? savedModelPath;
  final ValueChanged<String> onSelectModel;
  final Future<void> Function(String path) onModelImported;
  final Future<void> Function() onRefreshStatus;

  const ModelsScreen({
    super.key,
    required this.bridge,
    required this.activeModelId,
    required this.engineStatus,
    required this.savedModelPath,
    required this.onSelectModel,
    required this.onModelImported,
    required this.onRefreshStatus,
  });

  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  bool _isImporting = false;

  static const Map<String, String> _downloadUrls = {
    'whisper-tiny-q5':
        'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q5_1.bin',
    'whisper-base-q5':
        'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base-q5_1.bin',
    'whisper-small-q5':
        'https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-small-q5_1.bin',
  };

  Future<void> _importLocalModel() async {
    if (_isImporting) return;
    setState(() => _isImporting = true);
    try {
      final result = await widget.bridge.pickModelFile();
      if (result == null) return;
      final path = result['filePath'] as String?;
      final name = (result['fileName'] as String?) ?? 'نموذج محلي';
      if (path == null || path.isEmpty) return;

      await widget.onModelImported(path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تم استيراد وتحميل النموذج: $name')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تعذّر استيراد ملف النموذج.')),
      );
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<void> _copyUrl(String url, String name) async {
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم نسخ رابط تحميل $name — افتحه في المتصفح ثم استورده هنا'),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final active = ModelManager.byId(widget.activeModelId);
    final est3HrSize = ModelManager.estimateAudioMb(180);
    final est3HrTrans = ModelManager.estimateTranscribeMinutes(
      durationMinutes: 180,
      model: active,
      cpuFactor: 1.15,
    );
    final status = widget.engineStatus;
    final loadedName = (status.loadedModelPath ?? widget.savedModelPath)
        ?.split('/')
        .last;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'النماذج المحلية (مجانية 100%)',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            tooltip: 'تحديث حالة المحرك',
            onPressed: widget.onRefreshStatus,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Real native whisper.cpp engine status + direct .bin import card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: status.isReadyToTranscribe
                    ? const Color(0xFF10B981)
                    : cs.outlineVariant.withValues(alpha: 0.45),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      status.whisperCompiled
                          ? Icons.memory_rounded
                          : Icons.info_outline_rounded,
                      color: status.isReadyToTranscribe
                          ? const Color(0xFF10B981)
                          : const Color(0xFFE8282B),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        status.isReadyToTranscribe
                            ? 'محرك whisper.cpp جاهز للنسخ بدون إنترنت ✓'
                            : status.whisperCompiled
                                ? 'المحرك مدمج — استورد ملف نموذج .bin'
                                : 'وضع المعاينة (المحرك غير مدمج على هذا النظام)',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  loadedName != null
                      ? 'النموذج الحالي: $loadedName • أنوية المعالج: ${status.cpuCores} (خيوط النسخ: ${status.recommendedThreads})'
                      : 'التطبيق لا يطلب صلاحية الإنترنت لحماية خصوصيتك. نزّل ملف .bin مرة واحدة من متصفحك ثم اضغط «استيراد نموذج» بالأسفل.',
                  style: TextStyle(
                    fontSize: 12,
                    color: cs.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: _isImporting ? null : _importLocalModel,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFFE8282B),
                      foregroundColor: Colors.white,
                    ),
                    icon: _isImporting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.folder_open_rounded, size: 18),
                    label: Text(
                      _isImporting
                          ? 'جارٍ استيراد النموذج وتحميله...'
                          : 'استيراد ملف نموذج (.bin) من الهاتف',
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3-hour speed/storage estimator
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
            final isSelected = widget.activeModelId == m.id;
            final url = _downloadUrls[m.id];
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
                            onPressed: () => widget.onSelectModel(m.id),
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
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('📦 ${m.sizeMb} MB', style: const TextStyle(fontSize: 12)),
                        Text('🧠 ${m.ramMb} MB RAM', style: const TextStyle(fontSize: 12)),
                        Text(
                          '📄 ${m.expectedFileName}',
                          style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
                        ),
                      ],
                    ),
                    if (url != null) ...[
                      const SizedBox(height: 8),
                      Align(
                        alignment: AlignmentDirectional.centerStart,
                        child: TextButton.icon(
                          onPressed: () => _copyUrl(url, m.name),
                          icon: const Icon(Icons.link_rounded, size: 16),
                          label: const Text('نسخ رابط التحميل المجاني (.bin)'),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            visualDensity: VisualDensity.compact,
                          ),
                        ),
                      ),
                    ],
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
