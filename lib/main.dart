import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'models/recording.dart';
import 'screens/models_screen.dart';
import 'screens/player_transcript_screen.dart';
import 'screens/record_screen.dart';
import 'screens/recordings_list_screen.dart';
import 'screens/summary_screen.dart';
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
  int _tabIndex = 1; // Opens on iconic Record screen like Samsung Voice Recorder.
  String _activeModelId = 'whisper-base-q5';
  String? _storageDir;
  String? _savedModelPath;
  WhisperEngineStatus _engineStatus = WhisperEngineStatus.fromMap(null);
  List<RecordingItem> _recordings = RecordingRepository.buildSeedRecordings();
  String _selectedRecordingId = 'seed-lecture-3h';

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

    if (savedModel != null && await File(savedModel).exists()) {
      await _bridge.loadWhisperModel(savedModel);
    }
    final status = await _bridge.getWhisperStatus();

    if (!mounted) return;
    setState(() {
      if (loaded.isNotEmpty) {
        _recordings = loaded;
        _selectedRecordingId = loaded.first.id;
      }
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
    await _bridge.loadWhisperModel(path);
    await _refreshWhisperStatus();
  }

  RecordingItem get _selectedRecording => _recordings.firstWhere(
        (r) => r.id == _selectedRecordingId,
        orElse: () => _recordings.first,
      );

  Future<void> _saveRecordings(List<RecordingItem> next) async {
    setState(() => _recordings = next);
    await _repository.saveAll(next);
  }

  Future<void> _importAudioFile() async {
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
    setState(() {
      _selectedRecordingId = item.id;
      _tabIndex = 3; // Jump directly to ultra-fast transcription & summary tab.
    });
  }

  @override
  Widget build(BuildContext context) {
    const seed = Color(0xFFE8282B);
    final lightTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.light,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.light,
      ),
      scaffoldBackgroundColor: const Color(0xFFF5F5F7),
    );
    final darkTheme = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: ColorScheme.fromSeed(
        seedColor: seed,
        brightness: Brightness.dark,
      ),
      scaffoldBackgroundColor: const Color(0xFF0C0707),
    );

    return MaterialApp(
      title: 'صدى — مسجل الصوت الذكي',
      debugShowCheckedModeBanner: false,
      theme: lightTheme,
      darkTheme: darkTheme,
      themeMode: _darkMode ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: Scaffold(
        body: IndexedStack(
          index: _tabIndex,
          children: [
            RecordingsListScreen(
              recordings: _recordings,
              onOpenRecording: (rec) {
                setState(() {
                  _selectedRecordingId = rec.id;
                  _tabIndex = 2;
                });
              },
              onStartNewRecording: () => setState(() => _tabIndex = 1),
              onImportAudio: _importAudioFile,
            ),
            RecordScreen(
              bridge: _bridge,
              isDark: _darkMode,
              onToggleTheme: () => setState(() => _darkMode = !_darkMode),
              onRecordingSaved: (saved) async {
                await _saveRecordings([saved, ..._recordings]);
                setState(() {
                  _selectedRecordingId = saved.id;
                  _tabIndex = 3; // Open Summary & Transcription screen right after saving.
                });
              },
            ),
            PlayerTranscriptScreen(
              recording: _selectedRecording,
              bridge: _bridge,
              onOpenSummary: () => setState(() => _tabIndex = 3),
            ),
            SummaryScreen(
              recording: _selectedRecording,
              bridge: _bridge,
              engineStatus: _engineStatus,
              activeModelId: _activeModelId,
              onRecordingUpdated: (updated) async {
                final next = _recordings
                    .map((r) => r.id == updated.id ? updated : r)
                    .toList();
                await _saveRecordings(next);
              },
              onOpenModels: () => setState(() => _tabIndex = 4),
            ),
            ModelsScreen(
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
          ],
        ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: (idx) => setState(() => _tabIndex = idx),
          indicatorColor: const Color(0xFFE8282B).withValues(alpha: 0.16),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.list_alt_outlined),
              selectedIcon: Icon(Icons.list_alt_rounded, color: Color(0xFFE8282B)),
              label: 'التسجيلات',
            ),
            NavigationDestination(
              icon: Icon(Icons.mic_none_rounded),
              selectedIcon: Icon(Icons.mic_rounded, color: Color(0xFFE8282B)),
              label: 'تسجيل',
            ),
            NavigationDestination(
              icon: Icon(Icons.subtitles_outlined),
              selectedIcon: Icon(Icons.subtitles_rounded, color: Color(0xFFE8282B)),
              label: 'النص',
            ),
            NavigationDestination(
              icon: Icon(Icons.auto_awesome_outlined),
              selectedIcon: Icon(Icons.auto_awesome, color: Color(0xFFE8282B)),
              label: 'التلخيص',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded, color: Color(0xFFE8282B)),
              label: 'النماذج',
            ),
          ],
        ),
      ),
    );
  }
}
