import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'models/recording.dart';
import 'screens/models_screen.dart';
import 'screens/player_transcript_screen.dart';
import 'screens/record_screen.dart';
import 'screens/recordings_list_screen.dart';
import 'services/native_audio_bridge.dart';
import 'services/recording_repository.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const SadaRecorderApp());
}

class SadaRecorderApp extends StatefulWidget {
  const SadaRecorderApp({super.key});

  @override
  State<SadaRecorderApp> createState() => _SadaRecorderAppState();
}

class _SadaRecorderAppState extends State<SadaRecorderApp> {
  final NativeAudioBridge _bridge = NativeAudioBridge();
  RecordingRepository _repository = RecordingRepository();

  bool _darkMode = false;
  String _activeModelId = 'whisper-small-q5';
  String? _storageDir;
  String? _savedModelPath;
  WhisperEngineStatus _engineStatus = WhisperEngineStatus.fromMap(null);
  List<RecordingItem> _recordings = RecordingRepository.buildSeedRecordings();

  @override
  void initState() {
    super.initState();
    _initLocalStorage();
  }

  File? get _settingsFile =>
      _storageDir == null ? null : File('$_storageDir/sada_settings.json');

  Future<void> _initLocalStorage() async {
    final dir = await _bridge.getStorageDir();
    _storageDir = dir;
    _repository = RecordingRepository(storageDir: dir);
    final loaded = await _repository.loadAll();

    String? savedModel;
    String activeId = _activeModelId;
    try {
      final sf = _settingsFile;
      if (sf != null && await sf.exists()) {
        final map = jsonDecode(await sf.readAsString()) as Map<String, dynamic>;
        savedModel = map['modelPath'] as String?;
        activeId = (map['activeModelId'] as String?) ?? activeId;
      }
    } catch (_) {}

    // Always prefer the upgraded bundled ggml-small-q5_1.bin over legacy tiny model.
    if (savedModel != null &&
        !savedModel.contains('ggml-tiny-q5_1.bin') &&
        await File(savedModel).exists()) {
      await _bridge.loadWhisperModel(savedModel, useGpu: false);
    } else {
      final bundled = await _bridge.ensureBundledModel();
      if (bundled != null && bundled.isNotEmpty) {
        savedModel = bundled;
        activeId = 'whisper-small-q5';
      }
    }
    final status = await _bridge.getWhisperStatus();

    if (!mounted) return;
    setState(() {
      if (loaded.isNotEmpty) _recordings = loaded;
      _savedModelPath = savedModel;
      _activeModelId = activeId;
      _engineStatus = status;
    });
  }

  Future<void> _persistSettings() async {
    try {
      final sf = _settingsFile;
      if (sf == null) return;
      await sf.parent.create(recursive: true);
      await sf.writeAsString(
        jsonEncode({
          'activeModelId': _activeModelId,
          'modelPath': _savedModelPath,
        }),
      );
    } catch (_) {}
  }

  Future<void> _refreshWhisperStatus() async {
    final status = await _bridge.getWhisperStatus();
    if (!mounted) return;
    setState(() => _engineStatus = status);
  }

  Future<void> _onModelImported(String path) async {
    setState(() => _savedModelPath = path);
    await _persistSettings();
    await _bridge.loadWhisperModel(path, useGpu: false);
    await _refreshWhisperStatus();
  }

  Future<void> _saveRecordings(List<RecordingItem> next) async {
    setState(() => _recordings = next);
    await _repository.saveAll(next);
  }

  Future<void> _upsertRecording(RecordingItem updated) async {
    final next = _recordings.map((r) => r.id == updated.id ? updated : r).toList();
    await _saveRecordings(next);
  }

  Future<void> _deleteRecording(String id) async {
    final target = _recordings.cast<RecordingItem?>().firstWhere(
          (r) => r?.id == id,
          orElse: () => null,
        );
    if (target?.filePath != null && target!.filePath!.isNotEmpty) {
      await _bridge.deleteAudioFile(target.filePath!);
    }
    final next = _recordings.where((r) => r.id != id).toList();
    await _saveRecordings(next);
  }

  void _openPlayer(BuildContext navContext, RecordingItem rec) {
    Navigator.push(
      navContext,
      MaterialPageRoute<void>(
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: PlayerTranscriptScreen(
            recording: rec,
            bridge: _bridge,
            engineStatus: _engineStatus,
            activeModelId: _activeModelId,
            isDark: _darkMode,
            onRecordingUpdated: _upsertRecording,
            onOpenModels: () => _openModels(navContext),
            onDeleteRecording: () => _deleteRecording(rec.id),
          ),
        ),
      ),
    );
  }

  void _openRecorder(BuildContext navContext) {
    Navigator.push(
      navContext,
      MaterialPageRoute<void>(
        builder: (routeCtx) => Directionality(
          textDirection: TextDirection.rtl,
          child: RecordScreen(
            bridge: _bridge,
            isDark: _darkMode,
            onToggleTheme: () => setState(() => _darkMode = !_darkMode),
            onBack: () => Navigator.pop(routeCtx),
            onRecordingSaved: (saved) async {
              await _saveRecordings([saved, ..._recordings]);
              if (!navContext.mounted) return;
              Navigator.pushReplacement(
                routeCtx,
                MaterialPageRoute<void>(
                  builder: (_) => Directionality(
                    textDirection: TextDirection.rtl,
                    child: PlayerTranscriptScreen(
                      recording: saved,
                      bridge: _bridge,
                      engineStatus: _engineStatus,
                      activeModelId: _activeModelId,
                      isDark: _darkMode,
                      onRecordingUpdated: _upsertRecording,
                      onOpenModels: () => _openModels(navContext),
                      onDeleteRecording: () => _deleteRecording(saved.id),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  void _openModels(BuildContext navContext) {
    Navigator.push(
      navContext,
      MaterialPageRoute<void>(
        builder: (_) => Directionality(
          textDirection: TextDirection.rtl,
          child: ModelsScreen(
            bridge: _bridge,
            activeModelId: _activeModelId,
            engineStatus: _engineStatus,
            savedModelPath: _savedModelPath,
            onSelectModel: (id) async {
              setState(() => _activeModelId = id);
              await _persistSettings();
            },
            onModelImported: _onModelImported,
            onRefreshStatus: _refreshWhisperStatus,
          ),
        ),
      ),
    );
  }

  Future<void> _importAudioFile(BuildContext navContext) async {
    final imported = await _bridge.pickAudioFile();
    if (imported == null) return;
    final item = RecordingItem(
      id: 'imp-${DateTime.now().millisecondsSinceEpoch}',
      title: (imported['title'] as String?) ?? 'ملف صوتي مستورد',
      groupLabel: 'اليوم',
      dateLabel: 'مستورد الآن',
      filePath: imported['filePath'] as String?,
      durationMs: (imported['durationMs'] as num?)?.toInt() ?? 0,
      sizeBytes: (imported['sizeBytes'] as num?)?.toInt() ?? 0,
      mode: RecordingMode.standard,
      isTranscribed: false,
    );
    await _saveRecordings([item, ..._recordings]);
    if (!navContext.mounted) return;
    _openPlayer(navContext, item);
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFFEA3A2E);
    return MaterialApp(
      title: 'صدى — مسجل الصوت',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF6F4F7),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seed,
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E0909),
      ),
      themeMode: _darkMode ? ThemeMode.dark : ThemeMode.light,
      home: Builder(
        builder: (navCtx) => Directionality(
          textDirection: TextDirection.rtl,
          child: RecordingsListScreen(
            recordings: _recordings,
            engineStatus: _engineStatus,
            isDark: _darkMode,
            onOpenRecording: (rec) => _openPlayer(navCtx, rec),
            onStartNewRecording: () => _openRecorder(navCtx),
            onImportAudio: () => _importAudioFile(navCtx),
            onOpenModels: () => _openModels(navCtx),
            onToggleTheme: () => setState(() => _darkMode = !_darkMode),
            onDeleteRecording: _deleteRecording,
          ),
        ),
      ),
    );
  }
}
