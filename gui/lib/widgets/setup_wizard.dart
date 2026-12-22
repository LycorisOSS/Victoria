//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../main.dart';
import '../models/assistant_state.dart';
import '../services/app_strings.dart';
import '../services/backdrop_service.dart';
import '../services/daemon_client.dart';
import '../services/daemon_config.dart';
import '../services/display_scale.dart';
import '../services/wifi_service.dart';
import 'wifi_picker.dart';
import '../theme.dart';
import 'document_viewer.dart';
import 'link_share.dart';
import 'system_update_view.dart';

part 'settings_audio_voice.dart';
part 'settings_connectivity.dart';
part 'settings_display_about.dart';
part 'settings_engine_integrations.dart';
part 'setup_oauth_overlays.dart';

enum _SettingsSectionId {
  assistant,
  connectivity,
  audio,
  engine,
  voiceMatch,
  backdrop,
  about,
  integration,
  displaySize,
  systemUpdate,
}

class _SettingsSectionDef {
  final _SettingsSectionId id;
  final String titleKey;
  final String title;
  final String subtitleKey;
  final String subtitle;
  final IconData icon;
  final Color badgeColor;
  final bool endsGroup;

  const _SettingsSectionDef({
    required this.id,
    required this.titleKey,
    required this.title,
    required this.subtitleKey,
    required this.subtitle,
    required this.icon,
    required this.badgeColor,
    this.endsGroup = false,
  });
}

class _DeviceAboutInfo {
  final String model;
  final String osVersion;
  final String kernel;
  final String cpu;
  final String ram;
  final String storage;
  final String processes;
  final List<String> audioDevices;
  final List<String> usbDevices;

  const _DeviceAboutInfo({
    required this.model,
    required this.osVersion,
    required this.kernel,
    required this.cpu,
    required this.ram,
    required this.storage,
    required this.processes,
    required this.audioDevices,
    required this.usbDevices,
  });
}

class SetupWizardWidget extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback onFinish;
  final VoidCallback? onCancel;

  // Settings reuses the same sections, stacked instead of stepped.
  final bool settingsMode;

  const SetupWizardWidget({
    super.key,
    required this.daemonService,
    required this.onFinish,
    this.onCancel,
    this.settingsMode = false,
  });

  @override
  State<SetupWizardWidget> createState() => _SetupWizardWidgetState();
}

class _SetupWizardWidgetState extends State<SetupWizardWidget> {
  int _currentStep = 0;
  int _stepDirection = 1;
  static const int _totalSteps = 8;

  // Settings mode: null shows the category menu, otherwise the open section.
  int? _settingsSection;
  String? _integrationSubpage;
  String _soloistDownloadState = '';
  int _soloistDownloadProgress = 0;
  int _soloistDownloadSpeedBps = 0;
  String _soloistDownloadMessage = '';
  StreamSubscription<Map<String, dynamic>>? _downloadBinarySub;

  static const List<_SettingsSectionDef> _settingsSections = [
    _SettingsSectionDef(
      id: _SettingsSectionId.assistant,
      titleKey: 'sec_assistant_title',
      title: 'Assistant',
      subtitleKey: 'sec_assistant_sub',
      subtitle: 'Language, voice, and your name',
      icon: Icons.person_outline,
      badgeColor: Color(0xFFF48FB1),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.connectivity,
      titleKey: 'sec_connectivity_title',
      title: 'Connectivity',
      subtitleKey: 'sec_connectivity_sub',
      subtitle: 'Wi-Fi, Bluetooth, Airplane mode',
      icon: Icons.wifi,
      badgeColor: Color(0xFFFFB74D),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.audio,
      titleKey: 'sec_audio_title',
      title: 'Audio',
      subtitleKey: 'sec_audio_sub',
      subtitle: 'Microphone and speaker',
      icon: Icons.graphic_eq,
      badgeColor: Color(0xFFFFD54F),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.engine,
      titleKey: 'sec_engine_title',
      title: 'AI Engine',
      subtitleKey: 'sec_engine_sub',
      subtitle: 'Provider and API keys',
      icon: Icons.auto_awesome_outlined,
      badgeColor: Color(0xFF81C784),
      endsGroup: true,
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.voiceMatch,
      titleKey: 'sec_voice_match_title',
      title: 'Voice match',
      subtitleKey: 'sec_voice_match_sub',
      subtitle: 'Wake name and 3-step training',
      icon: Icons.record_voice_over_outlined,
      badgeColor: Color(0xFF64B5F6),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.backdrop,
      titleKey: 'sec_backdrop_title',
      title: 'Backdrop',
      subtitleKey: 'sec_backdrop_sub',
      subtitle: 'Ambient home screen style',
      icon: Icons.wallpaper_outlined,
      badgeColor: Color(0xFFBA68C8),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.displaySize,
      titleKey: 'sec_display_size_title',
      title: 'Display size',
      subtitleKey: 'sec_display_size_sub',
      subtitle: 'Display DPI and font size',
      icon: Icons.format_size_rounded,
      badgeColor: Color(0xFF7986CB),
      endsGroup: true,
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.about,
      titleKey: 'sec_about_title',
      title: 'About device',
      subtitleKey: 'sec_about_sub',
      subtitle: 'Victoria, OS, RAM, CPU, audio & USB',
      icon: Icons.perm_device_information_rounded,
      badgeColor: Color(0xFF4DD0E1),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.integration,
      titleKey: 'integration_title',
      title: 'Integration',
      subtitleKey: 'integration_sub',
      subtitle: 'NAS, Spotify, Smart Home & hosting',
      icon: Icons.extension_outlined,
      badgeColor: Color(0xFFB0BEC5),
    ),
    _SettingsSectionDef(
      id: _SettingsSectionId.systemUpdate,
      titleKey: 'sec_system_update_title',
      title: 'System update',
      subtitleKey: 'sec_system_update_sub',
      subtitle: 'Check and install Victoria updates',
      icon: Icons.system_update_rounded,
      badgeColor: Color(0xFF4DB6AC),
      endsGroup: true,
    ),
  ];

  static const List<
          ({String code, String locale, String title, String subtitle})>
      _languageOptions = [
    (
      code: 'vi',
      locale: 'vi-VN',
      title: 'Tiếng Việt',
      subtitle: 'Giọng đọc tự nhiên',
    ),
    (
      code: 'en',
      locale: 'en-US',
      title: 'English',
      subtitle: 'Natural US voice',
    ),
    (code: 'ja', locale: 'ja-JP', title: '日本語', subtitle: '自然な音声'),
  ];

  late String _selectedLanguage;
  String _selectedEngine = 'gemini';
  String _selectedSmartHome = 'homeassistant';
  bool _spotifyAlbumWallpaper = false;
  BackdropMode _backdropMode = BackdropMode.froggy;
  DisplayScaleConfig _displayScale = const DisplayScaleConfig();
  DisplaySettings _displaySettings = const DisplaySettings();
  late AssistantSettings _savedSettings;
  late final String _wakePhrase;

  bool _isTestingSpeaker = false;
  Timer? _speakerTestTimer;
  final ValueNotifier<({double level, bool isVirtual, bool unavailable})>
      _audioLevelNotifier = ValueNotifier((
    level: 0.0,
    isVirtual: false,
    unavailable: false,
  ));
  bool _audioOutputsLoaded = false;
  String _selectedAudioOutput = 'auto';
  List<({String value, String label})> _audioOutputOptions = const [
    (value: 'auto', label: 'Auto'),
  ];

  StreamSubscription<AudioLevel>? _audioLevelSub;

  final _wifiPasswordController = TextEditingController();
  List<WifiNetwork> _wifiNetworks = [];
  WifiNetwork? _selectedWifi;
  String? _connectedWifiSsid;
  bool _isScanningWifi = false;
  bool _isConnectingWifi = false;
  bool _isForgettingWifi = false;
  bool _wifiError = false;
  String? _wifiStatus;

  final _nameController = TextEditingController();
  final _geminiKeyController = TextEditingController();
  final _geminiModelController = TextEditingController(
    text: 'gemini-flash-latest',
  );
  final _googleClientIdController = TextEditingController();
  final _googleClientSecretController = TextEditingController();
  final _ollamaHostController = TextEditingController(
    text: 'http://localhost:11434/v1',
  );
  final _ollamaModelController = TextEditingController(text: 'qwen2.5:0.5b');
  final _ollamaApiKeyController = TextEditingController();
  final _openaiKeyController = TextEditingController();
  final _openaiBaseUrlController = TextEditingController(
    text: 'https://api.openai.com/v1',
  );
  final _openaiModelController = TextEditingController(text: 'gpt-4o-mini');
  final _groqKeyController = TextEditingController();
  final _groqModelController = TextEditingController(
    text: 'llama-3.3-70b-versatile',
  );
  bool _clearGeminiApiKey = false;
  bool _clearOpenAiApiKey = false;
  bool _clearGroqApiKey = false;
  bool _clearOllamaApiKey = false;
  final _haUrlController = TextEditingController(text: 'http://localhost:8123');
  final _haTokenController = TextEditingController();
  final _wakePhraseController = TextEditingController();

  bool _wakeEnrolling = false;
  int _enrollStep = 0;
  int _enrollTotal = 3;
  String _enrollPrompt = '';
  String _enrollHeard = '';
  String _enrollLearned = '';
  bool _enrollDone = false;

  Map<String, dynamic>? _oauthPromptData;
  String? _setupPortalUrl;
  String? _oauthSuccessMessage;
  bool _isSaving = false;
  Timer? _oauthSuccessTimer;
  Timer? _saveTimer;
  _DeviceAboutInfo? _deviceInfo;
  bool _loadingDeviceInfo = false;
  String? _connectivitySubmenu;
  bool _wifiEnabled = true;
  bool _bluetoothEnabled = true;
  bool _airplaneMode = false;
  bool _wifiEnabledBeforeAirplane = true;
  bool _bluetoothEnabledBeforeAirplane = true;
  bool _isScanningBt = false;
  bool _webhostEnabled = false;
  bool _webhostSftpEnabled = false;
  bool _webhostDeveloperSshEnabled = false;
  final _webhostPortController = TextEditingController(text: '8080');
  bool _spotifyResetPending = false;
  bool _nasEnabled = false;
  bool _nasReadOnly = false;
  bool _nasGuestOk = false;
  final _nasShareController = TextEditingController(text: 'victoria');
  final _nasUserController = TextEditingController(text: 'victoria');
  final _nasPassController = TextEditingController();
  bool _kodiEnabled = false;
  List<({String mac, String name, bool connected})> _btDevices = const [];
  String? _btError;

  StreamSubscription<Map<String, dynamic>>? _oauthPromptSub;
  StreamSubscription<String>? _oauthSuccessSub;
  StreamSubscription<Map<String, dynamic>>? _configResponseSub;
  StreamSubscription<Map<String, dynamic>>? _setupPortalSub;
  StreamSubscription<Map<String, dynamic>>? _wakeEnrollSub;

  @override
  void initState() {
    final sw = Stopwatch()..start();
    super.initState();
    AppStrings.preload().then((_) {
      if (mounted) setState(() {});
    });
    clearDaemonConfigCache();
    _backdropMode = loadBackdropMode();
    _displayScale = loadDisplayScaleConfig();
    _displaySettings = loadDisplaySettings();
    _spotifyAlbumWallpaper = loadSpotifyAlbumWallpaper();
    _wakePhrase = _displaySettings.wakePhrase;
    _wakePhraseController.text = _wakePhrase;
    _selectedLanguage = widget.daemonService.language;
    _applySavedSettings(loadAssistantSettings(), initial: true);

    _audioLevelSub = widget.daemonService.audioLevels.listen((level) {
      if (!mounted) return;
      final prev = _audioLevelNotifier.value;
      final target = _rmsToLevel(level.rms);
      _audioLevelNotifier.value = (
        level: prev.level * 0.55 + target * 0.45,
        isVirtual: level.virtualSource,
        unavailable: level.unavailable,
      );
    });
    widget.daemonService.connection.addListener(_handleConnectionChanged);

    _oauthPromptSub = widget.daemonService.oauthPrompts.listen((prompt) {
      if (mounted) {
        setState(() {
          _oauthPromptData = prompt;
        });
      }
    });

    _setupPortalSub = widget.daemonService.setupPortalEvents.listen((event) {
      if (!mounted) return;
      final active = event['active'] as bool? ?? false;
      final url = event['url'] as String? ?? '';
      setState(() {
        _setupPortalUrl = (active && url.isNotEmpty) ? url : null;
      });
    });

    _downloadBinarySub = widget.daemonService.downloadBinaryEvents.listen((
      event,
    ) {
      if (!mounted) return;
      if (event['id'] == 'soloist') {
        setState(() {
          _soloistDownloadState = event['state'] as String? ?? '';
          _soloistDownloadProgress =
              (event['progress'] as num?)?.toInt() ?? _soloistDownloadProgress;
          _soloistDownloadSpeedBps = (event['speed_bps'] as num?)?.toInt() ?? 0;
          _soloistDownloadMessage = event['message'] as String? ?? '';
        });
      }
    });
    if (File('/usr/local/bin/soloist').existsSync()) {
      _soloistDownloadState = 'installed';
    }

    _wakeEnrollSub = widget.daemonService.wakeEnrollEvents.listen((event) {
      if (!mounted) return;
      setState(() {
        _enrollStep = (event['step'] as num?)?.toInt() ?? 0;
        _enrollTotal = (event['total'] as num?)?.toInt() ?? 3;
        _enrollPrompt = event['prompt'] as String? ?? '';
        _enrollHeard = event['heard'] as String? ?? '';
        _enrollLearned = event['learned_alias'] as String? ?? '';
        _enrollDone = event['done'] as bool? ?? false;
        _wakeEnrolling = !_enrollDone;
      });
    });

    _oauthSuccessSub = widget.daemonService.oauthSuccesses.listen((provider) {
      if (mounted) {
        final label = provider == 'spotify' ? 'Spotify' : 'Google';
        setState(() {
          _oauthPromptData = null;
          _oauthSuccessMessage = 'Authorized $label successfully';
        });
        _reloadSavedSettings();
        _oauthSuccessTimer?.cancel();
        _oauthSuccessTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) {
            setState(() => _oauthSuccessMessage = null);
          }
        });
      }
    });

    _configResponseSub = widget.daemonService.configResponses.listen((
      response,
    ) {
      if (!mounted) return;
      final success = response['success'] as bool? ?? false;
      if (success) {
        final wasSaving = _isSaving;
        if (wasSaving) {
          _reloadSavedSettings();
        }
        if (_isSaving) {
          _saveTimer?.cancel();
          setState(() {
            _isSaving = false;
            if (!widget.settingsMode) _currentStep = _totalSteps - 1;
          });
        }
        if (widget.settingsMode && wasSaving) {
          final msg = (response['message'] as String? ?? '').trim();
          _showNotice(msg.isNotEmpty ? msg : 'Settings saved.');
        }
        return;
      }

      final message = response['message'] as String? ?? 'Configuration failed.';
      _saveTimer?.cancel();
      setState(() {
        _isSaving = false;
        _oauthPromptData = null;
      });
      _showNotice(message);
    });
    if (widget.settingsMode &&
        !widget.daemonService.simulate &&
        !Platform.environment.containsKey('FLUTTER_TEST') &&
        WifiService.isSupported) {
      _refreshActiveWifi();
    }
    sw.stop();
    debugPrint(
      '[PERF] SetupWizard initState (${widget.settingsMode ? "settings" : "wizard"}) took ${sw.elapsedMilliseconds}ms',
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final scoped = DisplaySettingsScope.maybeNotifierOf(context)?.value;
    if (scoped != null) {
      _displaySettings = scoped;
    }
  }

  @override
  void dispose() {
    widget.daemonService.connection.removeListener(_handleConnectionChanged);
    widget.daemonService.setAudioMonitor(false);
    _audioLevelSub?.cancel();
    _audioLevelNotifier.dispose();
    _speakerTestTimer?.cancel();
    _oauthSuccessTimer?.cancel();
    _saveTimer?.cancel();
    _oauthPromptSub?.cancel();
    _oauthSuccessSub?.cancel();
    _configResponseSub?.cancel();
    _setupPortalSub?.cancel();
    _wakeEnrollSub?.cancel();
    _downloadBinarySub?.cancel();
    if (_wakeEnrolling) {
      widget.daemonService.stopWakeEnroll();
    }
    if (_setupPortalUrl != null) {
      widget.daemonService.stopSetupPortal();
    }

    _nameController.dispose();
    _wakePhraseController.dispose();
    _webhostPortController.dispose();
    _nasShareController.dispose();
    _nasUserController.dispose();
    _nasPassController.dispose();
    _geminiKeyController.dispose();
    _geminiModelController.dispose();
    _googleClientIdController.dispose();
    _googleClientSecretController.dispose();
    _ollamaHostController.dispose();
    _ollamaModelController.dispose();
    _ollamaApiKeyController.dispose();
    _openaiKeyController.dispose();
    _openaiBaseUrlController.dispose();
    _openaiModelController.dispose();
    _groqKeyController.dispose();
    _groqModelController.dispose();
    _haUrlController.dispose();
    _haTokenController.dispose();
    _wifiPasswordController.dispose();

    super.dispose();
  }

  void _applySavedSettings(AssistantSettings settings, {bool initial = false}) {
    _savedSettings = settings;
    if (settings.language.isNotEmpty) {
      _selectedLanguage = settings.guiLanguage;
    }
    if (settings.llmProvider.isNotEmpty) {
      _selectedEngine = settings.llmProvider;
    }
    if (settings.smartHomeProvider.isNotEmpty) {
      _selectedSmartHome = settings.smartHomeProvider;
    }

    if (initial) {
      final runtimeName = widget.daemonService.userName ?? '';
      _nameController.text =
          runtimeName.isNotEmpty ? runtimeName : settings.userName;
    } else if (settings.userName.isNotEmpty) {
      _nameController.text = settings.userName;
    }

    _geminiModelController.text = settings.geminiModel;
    _googleClientIdController.text = settings.googleClientId;
    _openaiBaseUrlController.text = settings.openaiBaseUrl;
    _openaiModelController.text = settings.openaiModel;
    _groqModelController.text = settings.groqModel;
    _ollamaHostController.text = settings.ollamaEndpoint;
    _ollamaModelController.text = settings.ollamaModel;
    _haUrlController.text = settings.haUrl;
    _webhostEnabled = settings.webhostEnabled;
    _webhostSftpEnabled = settings.webhostSftpEnabled;
    _webhostDeveloperSshEnabled = settings.webhostDeveloperSshEnabled;
    _webhostPortController.text = '${settings.webhostPort}';
    _nasEnabled = settings.nasEnabled;
    _nasReadOnly = settings.nasReadOnly;
    _selectedAudioOutput = settings.audioPlaybackDevice;
    _nasGuestOk = settings.nasGuestOk;
    _nasShareController.text = settings.nasShareName;
    _nasUserController.text = settings.nasUsername;
    _kodiEnabled = settings.kodiEnabled;

    _geminiKeyController.clear();
    _googleClientSecretController.clear();
    _openaiKeyController.clear();
    _groqKeyController.clear();
    _ollamaApiKeyController.clear();
    _haTokenController.clear();
    _nasPassController.clear();
    _clearGeminiApiKey = false;
    _clearOpenAiApiKey = false;
    _clearGroqApiKey = false;
    _clearOllamaApiKey = false;
    _spotifyResetPending = false;
  }

  void _reloadSavedSettings() {
    clearDaemonConfigCache();
    final next = loadAssistantSettings();
    if (!mounted) return;
    setState(() => _applySavedSettings(next));
  }

  String? _resolveSecret(TextEditingController controller, bool pendingClear) {
    final value = controller.text.trim();
    if (value.isNotEmpty) return value;
    if (pendingClear) return '';
    return null;
  }

  bool _hasActiveCloudCredentials() {
    switch (_selectedEngine) {
      case 'gemini':
        final hasKey = _geminiKeyController.text.trim().isNotEmpty ||
            (_savedSettings.hasGeminiApiKey && !_clearGeminiApiKey);
        return hasKey || _savedSettings.hasGoogleRefreshToken;
      case 'openai':
        return _openaiKeyController.text.trim().isNotEmpty ||
            (_savedSettings.hasOpenAiApiKey && !_clearOpenAiApiKey);
      case 'groq':
        return _groqKeyController.text.trim().isNotEmpty ||
            (_savedSettings.hasGroqApiKey && !_clearGroqApiKey);
      default:
        return true;
    }
  }

  Future<void> _loadDeviceInfo() async {
    if (_loadingDeviceInfo) return;
    if (widget.daemonService.simulate) {
      setState(() {
        _loadingDeviceInfo = false;
        _deviceInfo = const _DeviceAboutInfo(
          model: 'Victoria Simulator',
          osVersion: 'Linux (Simulated)',
          kernel: 'Simulated',
          cpu: 'Simulated CPU',
          ram: '4.0 GB',
          storage: 'Simulated',
          processes: 'victoria-daemon, victoria-brain, soloist (simulated)',
          audioDevices: ['Auto (Simulated)'],
          usbDevices: ['No external USB devices'],
        );
      });
      return;
    }
    setState(() => _loadingDeviceInfo = true);

    String readFirstLine(String path) {
      try {
        final f = File(path);
        if (!f.existsSync()) return '';
        return f
            .readAsStringSync()
            .replaceAll('\x00', '')
            .trim()
            .split('\n')
            .first
            .trim();
      } catch (_) {
        return '';
      }
    }

    Future<String> runCmd(String exe, List<String> args) async {
      final res = await runProcessWithTimeout(
        exe,
        args,
        timeout: const Duration(seconds: 3),
      );
      if (res != null && res.exitCode == 0) {
        return res.stdout.toString().trim();
      }
      return '';
    }

    final cmdFutures = Future.wait<String>([
      runCmd('uname', ['-sr']),
      runCmd('df', ['-h', '/']),
      runCmd('pgrep', ['-a', 'victoria|soloist']),
      runCmd('aplay', ['-l']),
      runCmd('lsusb', []),
    ]);

    var model = readFirstLine('/proc/device-tree/model');
    if (model.isEmpty) {
      model = readFirstLine('/sys/class/dmi/id/product_name');
    }
    if (model.isEmpty) {
      model =
          '${Platform.operatingSystem} (${Platform.operatingSystemVersion})';
    }

    var osPretty = '';
    try {
      final osFile = File('/etc/os-release');
      if (osFile.existsSync()) {
        for (final line in osFile.readAsLinesSync()) {
          if (line.startsWith('PRETTY_NAME=')) {
            osPretty = line
                .substring('PRETTY_NAME='.length)
                .replaceAll('"', '')
                .trim();
            break;
          }
        }
      }
    } catch (_) {}
    if (osPretty.isEmpty) osPretty = Platform.operatingSystemVersion;

    final cmdResults = await cmdFutures;
    final kernel = cmdResults[0];

    var cpuModel = '';
    try {
      final cpuFile = File('/proc/cpuinfo');
      if (cpuFile.existsSync()) {
        for (final line in cpuFile.readAsLinesSync()) {
          if (line.startsWith('model name') ||
              line.startsWith('Model') ||
              line.startsWith('Hardware')) {
            final parts = line.split(':');
            if (parts.length > 1 && parts[1].trim().isNotEmpty) {
              cpuModel = parts[1].trim();
              break;
            }
          }
        }
      }
    } catch (_) {}
    var cpuTemp = '';
    final rawTemp = readFirstLine('/sys/class/thermal/thermal_zone0/temp');
    final milliC = int.tryParse(rawTemp);
    if (milliC != null && milliC > 0) {
      cpuTemp = ' • ${(milliC / 1000).toStringAsFixed(1)}°C';
    }
    final cpuSummary =
        '${cpuModel.isNotEmpty ? cpuModel : "CPU"} (${Platform.numberOfProcessors} cores)$cpuTemp';

    var ramSummary = 'Unavailable';
    try {
      final memFile = File('/proc/meminfo');
      if (memFile.existsSync()) {
        int totalKb = 0;
        int availKb = 0;
        for (final line in memFile.readAsLinesSync()) {
          if (line.startsWith('MemTotal:')) {
            totalKb = int.tryParse(line.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          } else if (line.startsWith('MemAvailable:')) {
            availKb = int.tryParse(line.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
          }
        }
        if (totalKb > 0) {
          final usedKb = (totalKb - availKb).clamp(0, totalKb);
          final usedGb = (usedKb / 1048576).toStringAsFixed(1);
          final totalGb = (totalKb / 1048576).toStringAsFixed(1);
          final pct = ((usedKb / totalKb) * 100).round();
          ramSummary = '$usedGb GB used / $totalGb GB total ($pct%)';
        }
      }
    } catch (_) {}

    var storageSummary = 'Unavailable';
    final dfOut = cmdResults[1];
    if (dfOut.isNotEmpty) {
      final lines = dfOut.split('\n');
      if (lines.length >= 2) {
        final cols = lines[1].trim().split(RegExp(r'\s+'));
        if (cols.length >= 5) {
          storageSummary = '${cols[2]} used / ${cols[1]} total (${cols[4]})';
        }
      }
    }

    final procOut = cmdResults[2];
    final procs = <String>[];
    if (procOut.contains('victoria-daemon')) procs.add('victoria-daemon');
    if (procOut.contains('victoria-brain')) procs.add('victoria-brain');
    if (procOut.contains('soloist')) procs.add('soloist');
    final procSummary = procs.isEmpty ? 'None detected' : procs.join(', ');

    final aplayOut = cmdResults[3];
    final audioList = <String>[];
    for (final line in aplayOut.split('\n')) {
      if (line.startsWith('card ')) {
        audioList.add(line.trim());
      }
    }

    final lsusbOut = cmdResults[4];
    final usbList = <String>[];
    for (final line in lsusbOut.split('\n')) {
      final idIdx = line.indexOf('ID ');
      if (idIdx >= 0 && idIdx + 13 < line.length) {
        final name = line.substring(idIdx + 13).trim();
        if (name.isNotEmpty && !name.toLowerCase().contains('root hub')) {
          usbList.add(name);
        }
      }
    }

    if (!mounted) return;
    setState(() {
      _loadingDeviceInfo = false;
      _deviceInfo = _DeviceAboutInfo(
        model: model,
        osVersion: osPretty,
        kernel: kernel.isNotEmpty ? kernel : Platform.operatingSystemVersion,
        cpu: cpuSummary,
        ram: ramSummary,
        storage: storageSummary,
        processes: procSummary,
        audioDevices:
            audioList.isEmpty ? const ['Default system output'] : audioList,
        usbDevices:
            usbList.isEmpty ? const ['No external USB devices'] : usbList,
      );
    });
  }

  String _s(String key, String fallback) {
    return AppStrings.get(_selectedLanguage, key, fallback: fallback);
  }

  String _sectionTitle(int index) {
    final sec = _settingsSections[index];
    return _s(sec.titleKey, sec.title);
  }

  String _sectionSubtitle(int index) {
    final sec = _settingsSections[index];
    return _s(sec.subtitleKey, sec.subtitle);
  }

  void _updateUi(VoidCallback fn) {
    if (mounted) setState(fn);
  }

  BorderRadius _groupedCardRadius(
    int index,
    int total, {
    double outer = 20,
    double inner = 6,
  }) {
    final isFirst = index == 0;
    final isLast = index == total - 1;
    return BorderRadius.only(
      topLeft: Radius.circular(isFirst ? outer : inner),
      topRight: Radius.circular(isFirst ? outer : inner),
      bottomLeft: Radius.circular(isLast ? outer : inner),
      bottomRight: Radius.circular(isLast ? outer : inner),
    );
  }

  void _setStep(int step) {
    if (step == _currentStep) return;
    setState(() {
      _stepDirection = step > _currentStep ? 1 : -1;
      _currentStep = step;
    });
    widget.daemonService.setAudioMonitor(step == 2);
    // Entering Wi-Fi scans straight away; the list refreshes on its own.
    if (step == 1 && !_isScanningWifi && _wifiNetworks.isEmpty) {
      _scanWifi();
    }
  }

  void _showNotice(
    String message, {
    Duration duration = const Duration(seconds: 3),
  }) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger
      ..clearSnackBars()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: duration,
          dismissDirection: DismissDirection.down,
        ),
      );
  }

  void _handleConnectionChanged() {
    if (!mounted) return;
    if (!widget.daemonService.isConnected && _isSaving) {
      _saveTimer?.cancel();
      setState(() => _isSaving = false);
      _showNotice('Daemon disconnected before the configuration saved.');
    }
    if (_currentStep == 2 && widget.daemonService.isConnected) {
      widget.daemonService.setAudioMonitor(true);
    }
  }

  double _rmsToLevel(double rms) {
    if (rms <= 1.0) return 0.0;
    final db = 20 * (math.log(rms / 32768.0) / math.ln10);
    return ((db + 60) / 60).clamp(0.0, 1.0).toDouble();
  }

  void _nextStep() {
    // The last step is the finish screen; leaving it completes setup.
    if (_currentStep >= _totalSteps - 1) {
      widget.onFinish();
      return;
    }

    if (_currentStep == 0 && _nameController.text.trim().isEmpty) {
      _showNotice('Enter your name to continue.');
      return;
    }

    if (_currentStep == _totalSteps - 2) {
      _saveConfiguration();
      return;
    }

    _setStep(_currentStep + 1);
  }

  void _saveConfiguration() {
    if (!widget.daemonService.isConnected) {
      _showNotice('Daemon not connected; configuration was not saved.');
      return;
    }

    setState(() => _isSaving = true);
    final webhostPort = int.tryParse(_webhostPortController.text.trim());
    final clampedWebhostPort = webhostPort?.clamp(1024, 65535);
    final nasShare = _nasShareController.text.trim();
    final nasUser = _nasUserController.text.trim();
    final nasPass = _nasPassController.text.trim();
    final sendWebhost = _webhostEnabled ||
        (clampedWebhostPort != null &&
            clampedWebhostPort != _savedSettings.webhostPort);
    final sendNas = _nasEnabled ||
        (nasShare.isNotEmpty && nasShare != _savedSettings.nasShareName) ||
        (nasUser.isNotEmpty && nasUser != _savedSettings.nasUsername) ||
        nasPass.isNotEmpty;
    if (!_hasActiveCloudCredentials()) {
      _showNotice(
        'No API key configured for $_selectedEngine; add a key before using cloud AI.',
      );
    }
    widget.daemonService.updateConfig(
      userName: _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : null,
      language: _selectedLanguage,
      llmProvider: _selectedEngine,
      wakePhrase: _wakePhraseController.text.trim().isNotEmpty
          ? _wakePhraseController.text.trim()
          : null,
      geminiApiKey: _resolveSecret(_geminiKeyController, _clearGeminiApiKey),
      geminiModel: _geminiModelController.text.trim().isNotEmpty
          ? _geminiModelController.text.trim()
          : null,
      googleClientId: _googleClientIdController.text.trim().isNotEmpty
          ? _googleClientIdController.text.trim()
          : null,
      googleClientSecret: _googleClientSecretController.text.trim().isNotEmpty
          ? _googleClientSecretController.text.trim()
          : null,
      openaiApiKey: _resolveSecret(_openaiKeyController, _clearOpenAiApiKey),
      openaiBaseUrl: _openaiBaseUrlController.text.trim().isNotEmpty
          ? _openaiBaseUrlController.text.trim()
          : null,
      openaiModel: _openaiModelController.text.trim().isNotEmpty
          ? _openaiModelController.text.trim()
          : null,
      groqApiKey: _resolveSecret(_groqKeyController, _clearGroqApiKey),
      groqModel: _groqModelController.text.trim().isNotEmpty
          ? _groqModelController.text.trim()
          : null,
      ollamaEndpoint: _ollamaHostController.text.trim().isNotEmpty
          ? _ollamaHostController.text.trim()
          : null,
      ollamaModel: _ollamaModelController.text.trim().isNotEmpty
          ? _ollamaModelController.text.trim()
          : null,
      ollamaApiKey: _resolveSecret(_ollamaApiKeyController, _clearOllamaApiKey),
      smarthomeProvider: _selectedSmartHome,
      haUrl: _haUrlController.text.trim().isNotEmpty
          ? _haUrlController.text.trim()
          : null,
      haToken: _haTokenController.text.trim().isNotEmpty
          ? _haTokenController.text.trim()
          : null,
      audioPlaybackDevice: _selectedAudioOutput,
      webhostPort: sendWebhost ? clampedWebhostPort : null,
      nasShareName: sendNas && nasShare.isNotEmpty ? nasShare : null,
      nasUsername: sendNas && nasUser.isNotEmpty ? nasUser : null,
      nasPassword: sendNas && nasPass.isNotEmpty ? nasPass : null,
    );
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || !_isSaving) return;
      setState(() => _isSaving = false);
      _showNotice('No response from the brain; configuration was not saved.');
    });
  }

  void _prevStep() {
    if (_currentStep > 0) {
      _setStep(_currentStep - 1);
    } else if (widget.onCancel != null) {
      widget.onCancel!();
    }
  }

  void _testSpeaker() {
    if (_isTestingSpeaker) return;
    if (!widget.daemonService.isConnected) {
      _showNotice('Daemon not connected');
      return;
    }
    widget.daemonService.testSpeaker(_nameController.text.trim());
    setState(() => _isTestingSpeaker = true);
    _speakerTestTimer?.cancel();
    // Covers the greeting; the brain starts playback a moment after dispatch.
    _speakerTestTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) {
        setState(() => _isTestingSpeaker = false);
      }
    });
  }

  Future<void> _refreshActiveWifi() async {
    final ssid = await WifiService.activeSsid();
    if (!mounted) return;
    setState(() {
      _connectedWifiSsid = ssid;
      if (ssid != null && _wifiStatus == null) {
        _wifiStatus = 'Connected to $ssid';
      }
    });
  }

  Future<void> _forgetWifi(String ssid) async {
    if (_isForgettingWifi) return;
    setState(() {
      _isForgettingWifi = true;
      _wifiError = false;
      _wifiStatus = 'Forgetting $ssid...';
    });
    String? error;
    if (!widget.daemonService.simulate) {
      error = await WifiService.forget(ssid);
    }
    if (!mounted) return;
    setState(() {
      _isForgettingWifi = false;
      _wifiError = error != null;
      if (error == null) {
        if (_connectedWifiSsid == ssid) _connectedWifiSsid = null;
        if (_selectedWifi?.ssid == ssid) _selectedWifi = null;
        _wifiStatus = 'Forgot $ssid';
      } else {
        _wifiStatus = error;
      }
    });
    _showNotice(error ?? 'Forgot $ssid.');
    if (error == null) {
      await _scanWifi();
    }
  }

  Future<void> _scanWifi() async {
    if (!WifiService.isSupported || _isScanningWifi) return;
    if (widget.daemonService.simulate) {
      setState(() {
        _isScanningWifi = false;
        _wifiError = false;
        _connectedWifiSsid = 'Victoria-Home';
        _wifiNetworks = const [
          WifiNetwork(
            ssid: 'Victoria-Home',
            signal: 88,
            security: 'WPA2',
            inUse: true,
          ),
          WifiNetwork(ssid: 'Guest-WiFi', signal: 62, security: 'WPA2'),
        ];
        _wifiStatus = 'Connected to Victoria-Home';
      });
      return;
    }
    setState(() {
      _isScanningWifi = true;
      _wifiStatus = null;
      _wifiError = false;
    });
    final status = await WifiService.checkStatus();
    if (!mounted) return;
    if (!status.hasNetworkManager) {
      setState(() {
        _isScanningWifi = false;
        _wifiNetworks = [];
        _wifiError = !status.isOnline;
        _wifiStatus = status.summary;
      });
      return;
    }
    final hasAdapter = await WifiService.hasWifiAdapter();
    final networks = hasAdapter ? await WifiService.scan() : <WifiNetwork>[];
    String? activeSsid;
    for (final n in networks) {
      if (n.inUse) {
        activeSsid = n.ssid;
        break;
      }
    }
    activeSsid ??= await WifiService.activeSsid();
    if (!mounted) return;
    setState(() {
      _isScanningWifi = false;
      _wifiNetworks = networks;
      _connectedWifiSsid = activeSsid;
      if (!hasAdapter) {
        _wifiError = true;
        _wifiStatus = 'No Wi-Fi adapter found.';
      } else if (networks.isEmpty) {
        _wifiStatus = status.isOnline ? status.summary : 'No networks found';
      } else if (activeSsid != null) {
        _wifiStatus = 'Connected to $activeSsid';
      } else {
        _wifiStatus = status.isOnline ? status.summary : 'Not connected';
      }
    });
  }

  void _selectWifi(WifiNetwork network) {
    setState(() {
      _selectedWifi = network;
      _wifiPasswordController.clear();
      _wifiStatus = null;
      _wifiError = false;
    });
  }

  Future<void> _connectWifi() async {
    final network = _selectedWifi;
    if (network == null) return;
    if (!network.isOpen && _wifiPasswordController.text.isEmpty) {
      setState(() {
        _wifiStatus = 'Enter the network password';
        _wifiError = true;
      });
      return;
    }
    if (_isConnectingWifi) return;

    setState(() {
      _isConnectingWifi = true;
      _wifiError = false;
      _wifiStatus = 'Connecting to ${network.ssid}...';
    });
    if (widget.daemonService.simulate) {
      setState(() {
        _isConnectingWifi = false;
        _wifiError = false;
        _wifiStatus = 'Connected to ${network.ssid}';
      });
      return;
    }
    final error = await WifiService.connect(
      network.ssid,
      _wifiPasswordController.text,
      security: network.security,
    );
    if (!mounted) return;
    setState(() {
      _isConnectingWifi = false;
      _wifiError = error != null;
      _wifiStatus = error ?? 'Connected to ${network.ssid}';
    });
    if (error == null) {
      await _scanWifi();
    }
  }

  Future<void> _startGoogleOAuth() async {
    if (!widget.daemonService.isConnected) {
      _showNotice('Daemon not connected');
      return;
    }
    final clientId = _googleClientIdController.text.trim();
    if (clientId.isEmpty) {
      _showNotice('Enter the Google OAuth Client ID first.');
      return;
    }
    final secret = _googleClientSecretController.text.trim();
    final nextResponse = widget.daemonService.configResponses.first.timeout(
      const Duration(seconds: 5),
      onTimeout: () => <String, dynamic>{
        'success': false,
        'timed_out': true,
        'message': 'Timed out saving Google OAuth credentials.',
      },
    );
    widget.daemonService.updateConfig(
      googleClientId: clientId,
      googleClientSecret: secret.isNotEmpty ? secret : null,
    );
    final resp = await nextResponse;
    if (!mounted) return;
    if (resp['success'] == true) {
      widget.daemonService.startOAuth('google');
    } else if (resp['timed_out'] == true) {
      _showNotice(
        resp['message'] as String? ??
            'Timed out saving Google OAuth credentials.',
      );
    }
  }

  Future<void> _openSoloistLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    try {
      await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
    } catch (_) {}
    if (!mounted) return;
    _showNotice('Copied link: $url');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (widget.settingsMode) return _buildSettingsShell(theme, scheme);

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 680;
        return Container(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLowest,
            borderRadius: BorderRadius.circular(28),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          padding: EdgeInsets.fromLTRB(
            wide ? 28 : 20,
            wide ? 24 : 16,
            wide ? 28 : 20,
            wide ? 20 : 14,
          ),
          child: Stack(
            children: [
              Column(
                children: [
                  Expanded(
                    child: wide
                        ? _buildTabletWizardBody(theme, scheme)
                        : Column(
                            children: [
                              _buildHeader(theme, scheme),
                              const SizedBox(height: 14),
                              Expanded(child: _buildAnimatedStepContent()),
                            ],
                          ),
                  ),
                  const SizedBox(height: 14),
                  _buildFooterNavigation(scheme),
                ],
              ),
              if (_setupPortalUrl != null)
                _buildSetupPortalOverlay(theme, scheme),
              if (_oauthPromptData != null) _buildOAuthOverlay(theme, scheme),
              if (_oauthSuccessMessage != null)
                _buildSuccessBanner(theme, scheme),
            ],
          ),
        );
      },
    );
  }

  static const List<({IconData icon, String title, String subtitle})>
      _wizardStepMeta = [
    (
      icon: Icons.translate_rounded,
      title: 'Welcome to Victoria',
      subtitle:
          'Pick your language and name so the assistant knows how to greet you.',
    ),
    (
      icon: Icons.wifi_rounded,
      title: 'Connect to Wi-Fi',
      subtitle: 'Get online for speech models, smart home control, and music.',
    ),
    (
      icon: Icons.graphic_eq_rounded,
      title: 'Check audio',
      subtitle: 'Verify your microphone input level and test speaker output.',
    ),
    (
      icon: Icons.auto_awesome_rounded,
      title: 'Choose your AI',
      subtitle:
          'Select an AI provider and tap ? next to any key to see how to get it.',
    ),
    (
      icon: Icons.record_voice_over_rounded,
      title: 'Teach your voice',
      subtitle: 'Set your wake phrase and teach Victoria how you pronounce it.',
    ),
    (
      icon: Icons.hub_rounded,
      title: 'Connect services',
      subtitle:
          'Link Home Assistant and Spotify Soloist for smart home and music.',
    ),
    (
      icon: Icons.wallpaper_rounded,
      title: 'Ambient backdrop',
      subtitle: 'Choose what appears on screen while Victoria is idle.',
    ),
    (
      icon: Icons.check_circle_rounded,
      title: 'You’re all set',
      subtitle: 'Review your setup and start talking to Victoria.',
    ),
  ];

  Widget _buildTabletWizardBody(ThemeData theme, ColorScheme scheme) {
    final meta =
        _wizardStepMeta[_currentStep.clamp(0, _wizardStepMeta.length - 1)];
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 280,
          child: Padding(
            padding: const EdgeInsets.only(right: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: scheme.primaryContainer,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Icon(
                        meta.icon,
                        size: 26,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                    const Spacer(),
                    _buildBrandDots(),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'Step ${_currentStep + 1} of $_totalSteps',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  meta.title,
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  meta.subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (_currentStep + 1) / _totalSteps,
                    minHeight: 6,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
                const Spacer(),
                ActionChip(
                  avatar: const Icon(Icons.qr_code_2, size: 18),
                  label: const Text('Phone setup'),
                  onPressed: () {
                    if (!widget.daemonService.isConnected) {
                      _showNotice('Connect to the daemon to open Phone Setup.');
                      return;
                    }
                    widget.daemonService.startSetupPortal();
                  },
                ),
              ],
            ),
          ),
        ),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(
                color: scheme.outlineVariant.withValues(alpha: 0.25),
              ),
            ),
            padding: const EdgeInsets.all(22),
            child: _buildAnimatedStepContent(),
          ),
        ),
      ],
    );
  }

  Widget _buildAnimatedStepContent() {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeInCubic,
      transitionBuilder: (child, animation) {
        final isIncoming = child.key == ValueKey(_currentStep);
        final beginOffset = isIncoming
            ? Offset(_stepDirection * 0.14, 0)
            : Offset(-_stepDirection * 0.14, 0);
        return SlideTransition(
          position: Tween<Offset>(
            begin: beginOffset,
            end: Offset.zero,
          ).animate(animation),
          child: FadeTransition(opacity: animation, child: child),
        );
      },
      child: KeyedSubtree(
        key: ValueKey(_currentStep),
        child: _buildCurrentStepContent(),
      ),
    );
  }

  Widget _buildSettingsShell(ThemeData theme, ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 18, 24, 16),
      child: Stack(
        children: [
          Column(
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // Foldable-style two-pane once the window is wide enough
                    // for a list beside its detail; drill down below that.
                    return constraints.maxWidth >= 840
                        ? _buildWideSettings(theme, scheme)
                        : _buildNarrowSettings(theme, scheme);
                  },
                ),
              ),
              const SizedBox(height: 12),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton(
                    onPressed: _isSaving ? null : widget.onFinish,
                    child: Text(_s('close', 'Close')),
                  ),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      OutlinedButton.icon(
                        onPressed: _isSaving
                            ? null
                            : () {
                                if (!widget.daemonService.isConnected) {
                                  _showNotice(
                                    'Connect to the daemon to open the Web Portal.',
                                  );
                                  return;
                                }
                                widget.daemonService.startSetupPortal();
                              },
                        icon: const Icon(Icons.qr_code_2, size: 18),
                        label: const Text('Web Portal'),
                      ),
                      const SizedBox(width: 10),
                      FilledButton(
                        onPressed: _isSaving ? null : _saveSettings,
                        child: _isSaving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(_s('save', 'Save')),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
          if (_setupPortalUrl != null) _buildSetupPortalOverlay(theme, scheme),
          if (_oauthPromptData != null) _buildOAuthOverlay(theme, scheme),
          if (_oauthSuccessMessage != null) _buildSuccessBanner(theme, scheme),
        ],
      ),
    );
  }

  Widget _buildWideSettings(ThemeData theme, ColorScheme scheme) {
    final open = _settingsSection ?? 0;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(
          width: 340,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 6, bottom: 12),
                child: Text(
                  _s('settings_title', 'Settings'),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Expanded(
                child: _buildSettingsList(theme, scheme, open, compact: false),
              ),
            ],
          ),
        ),
        const SizedBox(width: 28),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (open != 6) ...[
                Text(
                  _sectionTitle(open),
                  style: theme.textTheme.headlineMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 16),
              ],
              Expanded(child: _buildSettingsSection(open)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNarrowSettings(ThemeData theme, ColorScheme scheme) {
    final open = _settingsSection;
    return Column(
      children: [
        Row(
          children: [
            if (open == null)
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primaryContainer,
                ),
                child: Icon(
                  Icons.settings_outlined,
                  size: 18,
                  color: scheme.onPrimaryContainer,
                ),
              )
            else
              IconButton(
                tooltip: 'Back',
                onPressed: () {
                  setState(() => _settingsSection = null);
                  widget.daemonService.setAudioMonitor(false);
                },
                icon: const Icon(Icons.arrow_back),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                open == null
                    ? _s('settings_title', 'Settings')
                    : _sectionTitle(open),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: open == null
              ? _buildSettingsList(theme, scheme, -1, compact: true)
              : _buildSettingsSection(open),
        ),
      ],
    );
  }

  Widget _buildSettingsList(
    ThemeData theme,
    ColorScheme scheme,
    int selected, {
    required bool compact,
  }) {
    return ListView.builder(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.zero,
      itemCount: _settingsSections.length,
      itemBuilder: (context, index) {
        final section = _settingsSections[index];
        final active = !compact && index == selected;
        final badgeColor = section.badgeColor;

        final isFirstInGroup =
            index == 0 || _settingsSections[index - 1].endsGroup;
        final isLastInGroup =
            index == _settingsSections.length - 1 || section.endsGroup;

        final topRadius = Radius.circular(isFirstInGroup ? 22 : 6);
        final bottomRadius = Radius.circular(isLastInGroup ? 22 : 6);
        final radius = BorderRadius.only(
          topLeft: topRadius,
          topRight: topRadius,
          bottomLeft: bottomRadius,
          bottomRight: bottomRadius,
        );

        return Padding(
          padding: EdgeInsets.only(bottom: isLastInGroup ? 14 : 2),
          child: Material(
            color: active ? scheme.secondaryContainer : scheme.surfaceContainer,
            borderRadius: radius,
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () {
                setState(() => _settingsSection = index);
                widget.daemonService.setAudioMonitor(
                  section.id == _SettingsSectionId.audio,
                );
                if (section.id == _SettingsSectionId.about &&
                    _deviceInfo == null) {
                  _loadDeviceInfo();
                }
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: badgeColor,
                      ),
                      child: Icon(
                        section.icon,
                        size: 20,
                        color: scheme.surfaceContainerLowest,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _sectionTitle(index),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: active
                                  ? scheme.onSecondaryContainer
                                  : scheme.onSurface,
                            ),
                          ),
                          Text(
                            _sectionSubtitle(index),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: active
                                  ? scheme.onSecondaryContainer.withValues(
                                      alpha: 0.78,
                                    )
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (compact)
                      Icon(
                        Icons.chevron_right,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildSettingsSection(int index) {
    switch (_settingsSections[index].id) {
      case _SettingsSectionId.assistant:
        return _buildLanguageStep();
      case _SettingsSectionId.connectivity:
        return widget.settingsMode
            ? _buildConnectivityStep()
            : _buildWifiStep();
      case _SettingsSectionId.audio:
        return _buildAudioCalibrationStep();
      case _SettingsSectionId.engine:
        return _buildEngineStep();
      case _SettingsSectionId.voiceMatch:
        return _buildVoiceMatchStep();
      case _SettingsSectionId.backdrop:
        return _buildBackdropStep();
      case _SettingsSectionId.displaySize:
        return _buildDisplaySizeStep();
      case _SettingsSectionId.about:
        return _buildAboutDeviceStep();
      case _SettingsSectionId.integration:
        return _buildIntegrationSection();
      case _SettingsSectionId.systemUpdate:
        return SystemUpdateView(daemonService: widget.daemonService);
    }
  }

  Widget _buildHeader(ThemeData theme, ColorScheme scheme) {
    return Column(
      children: [
        Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.primaryContainer,
              ),
              child: Icon(
                Icons.auto_awesome,
                size: 18,
                color: scheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Setup',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    'Step ${_currentStep + 1} of $_totalSteps',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            _buildBrandDots(),
            const SizedBox(width: 6),
            IconButton(
              onPressed: () {
                if (!widget.daemonService.isConnected) {
                  _showNotice('Connect to the daemon to open Phone Setup.');
                  return;
                }
                widget.daemonService.startSetupPortal();
              },
              icon: const Icon(Icons.qr_code_2, size: 20),
              tooltip: 'Phone setup portal',
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 12),
        ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(
            value: (_currentStep + 1) / _totalSteps,
            minHeight: 4,
            backgroundColor: scheme.surfaceContainerHighest,
          ),
        ),
      ],
    );
  }

  Widget _buildBrandDots() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(VictoriaTheme.googleColors.length, (index) {
        return Container(
          margin: const EdgeInsets.only(left: 4),
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: VictoriaTheme.googleColors[index],
          ),
        );
      }),
    );
  }

  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case 0:
        return _buildLanguageStep();
      case 1:
        return widget.settingsMode
            ? _buildConnectivityStep()
            : _buildWifiStep();
      case 2:
        return _buildAudioCalibrationStep();
      case 3:
        return _buildEngineStep();
      case 4:
        return _buildVoiceMatchStep();
      case 5:
        return _buildServicesStep();
      case 6:
        return _buildBackdropStep();
      case 7:
        return _buildFinishStep();
      default:
        return const SizedBox.shrink();
    }
  }

  Future<void> _loadAudioOutputs() async {
    _audioOutputsLoaded = true;
    final options = <({String value, String label})>[
      (value: 'auto', label: 'Auto'),
    ];
    if (!widget.daemonService.simulate &&
        !Platform.environment.containsKey('FLUTTER_TEST')) {
      final res = await runProcessWithTimeout(
          'aplay',
          [
            '-l',
          ],
          timeout: const Duration(seconds: 4));
      if (res != null && res.exitCode == 0) {
        final seen = <String>{};
        final pattern = RegExp(r'^card\s+(\d+):\s+\S+\s+\[([^\]]+)\]');
        for (final line in res.stdout.toString().split('\n')) {
          final match = pattern.firstMatch(line.trim());
          if (match == null) continue;
          final card = match.group(1)!;
          final name = match.group(2)!.trim();
          final value = 'hw:$card,0';
          if (seen.add(value)) {
            options.add((value: value, label: '$name (card $card)'));
          }
        }
      }
    }
    if (_selectedAudioOutput != 'auto' &&
        !options.any((o) => o.value == _selectedAudioOutput)) {
      options.add((value: _selectedAudioOutput, label: _selectedAudioOutput));
    }
    if (!mounted) return;
    setState(() => _audioOutputOptions = options);
  }

  Future<void> _toggleWifi(bool enabled) async {
    setState(() {
      _wifiEnabled = enabled;
      if (enabled && _airplaneMode) {
        _airplaneMode = false;
      }
    });
    if (widget.daemonService.simulate) return;
    await runProcessWithTimeout(
        'nmcli',
        [
          'radio',
          'wifi',
          enabled ? 'on' : 'off',
        ],
        timeout: const Duration(seconds: 4));
  }

  Future<void> _toggleBluetooth(bool enabled) async {
    setState(() {
      _bluetoothEnabled = enabled;
      _btError = null;
      if (enabled && _airplaneMode) {
        _airplaneMode = false;
      }
    });
    if (widget.daemonService.simulate) return;
    final res = await runProcessWithTimeout(
        'rfkill',
        [
          enabled ? 'unblock' : 'block',
          'bluetooth',
        ],
        timeout: const Duration(seconds: 4));
    if (res == null) {
      if (!mounted) return;
      setState(() {
        _bluetoothEnabled = !enabled;
        _btError = 'Bluetooth tools (rfkill/bluetoothctl) are not available.';
      });
    } else if (res.exitCode != 0 && mounted) {
      setState(() {
        _bluetoothEnabled = !enabled;
        _btError =
            'Bluetooth radio control failed (rfkill exit ${res.exitCode}).';
      });
    }
  }

  Future<void> _toggleAirplaneMode(bool enabled) async {
    if (enabled) {
      _wifiEnabledBeforeAirplane = _wifiEnabled;
      _bluetoothEnabledBeforeAirplane = _bluetoothEnabled;
      setState(() {
        _airplaneMode = true;
        _wifiEnabled = false;
        _bluetoothEnabled = false;
      });
      await Future.wait([
        _setRadio('wifi', false),
        _setRadio('bluetooth', false),
      ]);
    } else {
      final restoreWifi = _wifiEnabledBeforeAirplane;
      final restoreBt = _bluetoothEnabledBeforeAirplane;
      setState(() {
        _airplaneMode = false;
        _wifiEnabled = restoreWifi;
        _bluetoothEnabled = restoreBt;
      });
      await Future.wait([
        if (restoreWifi) _setRadio('wifi', true),
        if (restoreBt) _setRadio('bluetooth', true),
      ]);
    }
  }

  Future<void> _setRadio(String type, bool on) async {
    if (widget.daemonService.simulate) return;
    try {
      if (type == 'wifi') {
        await Process.run('nmcli', [
          'radio',
          'wifi',
          on ? 'on' : 'off',
        ]).timeout(const Duration(seconds: 3));
      } else {
        await Process.run('rfkill', [
          on ? 'unblock' : 'block',
          'bluetooth',
        ]).timeout(const Duration(seconds: 3));
      }
    } catch (_) {}
  }

  Future<void> _scanBluetooth() async {
    if (_isScanningBt) return;
    if (widget.daemonService.simulate) {
      setState(() {
        _btDevices = const [
          (
            mac: '00:11:22:33:44:55',
            name: 'Simulated Speaker',
            connected: true,
          ),
        ];
        _isScanningBt = false;
      });
      return;
    }
    setState(() {
      _isScanningBt = true;
      _btError = null;
    });
    final found = <({String mac, String name, bool connected})>[];
    String? btErr;
    try {
      await runProcessWithTimeout(
          'bluetoothctl',
          [
            '--timeout',
            '4',
            'scan',
            'on',
          ],
          timeout: const Duration(seconds: 6));
      final results = await Future.wait<ProcessResult?>([
        runProcessWithTimeout(
            'bluetoothctl',
            [
              'devices',
            ],
            timeout: const Duration(seconds: 4)),
        runProcessWithTimeout(
            'bluetoothctl',
            [
              'devices',
              'Connected',
            ],
            timeout: const Duration(seconds: 4)),
      ]);
      final res = results[0];
      final connectedRes = results[1];
      final connectedMacs = <String>{};
      if (connectedRes != null && connectedRes.exitCode == 0) {
        final macPattern = RegExp(r'^Device\s+([0-9A-Fa-f:]{17})\b');
        for (final line in connectedRes.stdout.toString().split('\n')) {
          final m = macPattern.firstMatch(line.trim());
          if (m != null) {
            connectedMacs.add(m.group(1)!.toUpperCase());
          }
        }
      }
      if (res == null) {
        btErr = 'Bluetooth tools (bluetoothctl) are not available.';
      } else if (res.exitCode != 0) {
        btErr = 'Bluetooth scan failed (bluetoothctl exit ${res.exitCode}).';
      } else {
        final devPattern = RegExp(r'^Device\s+([0-9A-Fa-f:]{17})\s+(.+)$');
        for (final line in res.stdout.toString().split('\n')) {
          final m = devPattern.firstMatch(line.trim());
          if (m != null) {
            final mac = m.group(1)!;
            final name = m.group(2)!.trim();
            found.add((
              mac: mac,
              name: name,
              connected: connectedMacs.contains(mac.toUpperCase()),
            ));
          }
        }
      }
    } catch (_) {
      btErr = 'Bluetooth tools (bluetoothctl) are not available.';
    }
    if (!mounted) return;
    setState(() {
      _btDevices = found;
      _btError = btErr;
      _isScanningBt = false;
    });
  }

  Future<void> _toggleBtConnect(String mac, bool currentlyConnected) async {
    if (widget.daemonService.simulate) {
      setState(() {
        _btDevices = [
          for (final d in _btDevices)
            d.mac == mac
                ? (mac: d.mac, name: d.name, connected: !currentlyConnected)
                : d,
        ];
      });
      return;
    }
    if (!currentlyConnected) {
      await runProcessWithTimeout(
          'bluetoothctl',
          [
            'pair',
            mac,
          ],
          timeout: const Duration(seconds: 8));
      await runProcessWithTimeout(
          'bluetoothctl',
          [
            'trust',
            mac,
          ],
          timeout: const Duration(seconds: 4));
    }
    final res = await runProcessWithTimeout(
        'bluetoothctl',
        [
          currentlyConnected ? 'disconnect' : 'connect',
          mac,
        ],
        timeout: const Duration(seconds: 6));
    if (res == null) {
      if (mounted) {
        setState(
          () => _btError = 'Bluetooth tools (bluetoothctl) are not available.',
        );
      }
    } else if (res.exitCode != 0 && mounted) {
      setState(() {
        _btError =
            'Bluetooth ${currentlyConnected ? 'disconnect' : 'connect'} failed.';
      });
    }
    await _scanBluetooth();
  }

  Widget _buildSurfaceCard(ColorScheme scheme, {required Widget child}) {
    return Card(
      color: scheme.surfaceContainer,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(padding: const EdgeInsets.all(18), child: child),
    );
  }

  static const Map<String, ({String title, List<String> steps, String url})>
      _apiKeyHelpGuides = {
    'gemini': (
      title: 'Get a Gemini API key',
      steps: [
        '1. Sign in to Google AI Studio with your Google account.',
        '2. Open API Keys and click Create API key.',
        '3. Copy the key and paste it into the Gemini API Key field.',
      ],
      url: 'https://aistudio.google.com/apikey',
    ),
    'google_oauth': (
      title: 'Get a Google OAuth client',
      steps: [
        '1. Open Google Cloud Console -> APIs & Services -> Credentials.',
        '2. Create an OAuth 2.0 Client ID with type "TVs and Limited Input devices".',
        '3. Copy the Client ID and Client Secret, then tap Sign in with Google.',
      ],
      url: 'https://console.cloud.google.com/apis/credentials',
    ),
    'openai': (
      title: 'Get an OpenAI API key',
      steps: [
        '1. Sign in to the OpenAI Platform dashboard.',
        '2. Go to API keys and click Create new secret key.',
        '3. Copy the sk-... key and paste it here.',
      ],
      url: 'https://platform.openai.com/api-keys',
    ),
    'groq': (
      title: 'Get a Groq API key',
      steps: [
        '1. Sign in to GroqCloud Console.',
        '2. Open API Keys and click Create API Key.',
        '3. Copy the gsk_... key and paste it here.',
      ],
      url: 'https://console.groq.com/keys',
    ),
    'ollama': (
      title: 'Set up local Ollama',
      steps: [
        '1. Install Ollama or run llama.cpp on your host/Pi.',
        '2. Pull a model (e.g. ollama pull qwen2.5:0.5b).',
        '3. Keep http://localhost:11434/v1 or enter your LAN server URL.',
      ],
      url: 'https://ollama.com/download',
    ),
    'ha_token': (
      title: 'Get a Home Assistant token',
      steps: [
        '1. Open your Home Assistant web UI and tap your profile.',
        '2. Scroll to Security -> Long-Lived Access Tokens.',
        '3. Click Create Token, name it Victoria, and paste the token here.',
      ],
      url: 'http://localhost:8123/profile/security',
    ),
    'soloist': (
      title: 'Get a Spotify Soloist API key',
      steps: [
        '1. Sign in to Spotify for Developers with a Premium account.',
        '2. Open the Soloist API Key page and accept the terms.',
        '3. Generate your spak_... key and paste it here.',
      ],
      url: 'https://developer.spotify.com/dashboard/soloist',
    ),
  };

  Future<void> _showApiKeyHelpDialog(String helpKey) async {
    final guide = _apiKeyHelpGuides[helpKey];
    if (guide == null) return;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: scheme.surfaceContainerHigh,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        icon: Icon(Icons.help_outline_rounded, color: scheme.primary, size: 28),
        title: Text(guide.title),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final step in guide.steps) ...[
                Text(
                  step,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 6),
              ],
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: () => _openSoloistLink(guide.url),
                icon: const Icon(Icons.open_in_new_rounded, size: 18),
                label: Text(guide.url, overflow: TextOverflow.ellipsis),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(_s('close', 'Close')),
          ),
        ],
      ),
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool obscureText = false,
    BorderRadius? borderRadius,
    String? helpKey,
    VoidCallback? onClear,
    bool pendingClear = false,
    ValueChanged<String>? onChanged,
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final effectiveHint = pendingClear ? 'Will be cleared on save' : hint;
    if (widget.settingsMode) {
      final raw = controller.text.trim();
      final displayValue = raw.isEmpty
          ? (effectiveHint ?? 'Not set')
          : (obscureText ? '••••••••' : raw);
      final cleanLabel = label.replaceAll('*', '').trim();
      final radius = borderRadius ?? BorderRadius.circular(20);
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () async {
            final changed = await _openEditPreferenceDialog(
              controller: controller,
              title: cleanLabel,
              hint: effectiveHint,
              obscureText: obscureText,
            );
            if (changed) {
              onChanged?.call(controller.text);
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cleanLabel,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        displayValue,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: pendingClear && raw.isEmpty
                              ? scheme.error
                              : (raw.isEmpty
                                  ? scheme.onSurfaceVariant.withValues(
                                      alpha: 0.7,
                                    )
                                  : scheme.onSurfaceVariant),
                        ),
                      ),
                    ],
                  ),
                ),
                if (onClear != null)
                  TextButton(
                    onPressed: onClear,
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: Size.zero,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      foregroundColor: scheme.error,
                    ),
                    child: Text(_s('clear', 'Clear')),
                  ),
                if (helpKey != null)
                  IconButton(
                    icon: const Icon(Icons.help_outline_rounded, size: 19),
                    color: scheme.onSurfaceVariant,
                    tooltip: 'How to get this key',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _showApiKeyHelpDialog(helpKey),
                  ),
                Icon(
                  Icons.edit_outlined,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget? suffix;
    if (onClear != null || helpKey != null) {
      suffix = Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onClear != null)
            TextButton(
              onPressed: onClear,
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                minimumSize: Size.zero,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                foregroundColor: scheme.error,
              ),
              child: Text(_s('clear', 'Clear')),
            ),
          if (helpKey != null)
            IconButton(
              icon: const Icon(Icons.help_outline_rounded, size: 20),
              tooltip: 'How to get this key',
              onPressed: () => _showApiKeyHelpDialog(helpKey),
            ),
        ],
      );
    }

    return TextField(
      controller: controller,
      obscureText: obscureText,
      onChanged: onChanged,
      style: TextStyle(color: scheme.onSurface, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        hintText: effectiveHint,
        filled: true,
        fillColor: scheme.surfaceContainer,
        suffixIcon: suffix,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
    );
  }

  Future<bool> _openEditPreferenceDialog({
    required TextEditingController controller,
    required String title,
    String? hint,
    bool obscureText = false,
  }) async {
    final draft = TextEditingController(text: controller.text);
    var obscured = obscureText;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogCtx) {
        final theme = Theme.of(dialogCtx);
        final scheme = theme.colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: scheme.surfaceContainer,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(28),
              ),
              title: Text(
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              content: TextField(
                controller: draft,
                autofocus: true,
                obscureText: obscured,
                style: TextStyle(color: scheme.onSurface, fontSize: 15),
                decoration: InputDecoration(
                  hintText: hint,
                  hintStyle: TextStyle(color: scheme.onSurfaceVariant),
                  filled: true,
                  fillColor: scheme.surfaceContainerLowest,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide.none,
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(16),
                    borderSide: BorderSide(color: scheme.primary, width: 1.5),
                  ),
                  suffixIcon: obscureText
                      ? IconButton(
                          tooltip: obscured ? 'Show value' : 'Hide value',
                          icon: Icon(
                            obscured
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                          ),
                          onPressed: () =>
                              setDialogState(() => obscured = !obscured),
                        )
                      : null,
                ),
                onSubmitted: (value) => Navigator.of(dialogCtx).pop(value),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: Text(_s('cancel', 'Cancel')),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(draft.text),
                  child: Text(_s('ok', 'OK')),
                ),
              ],
            );
          },
        );
      },
    );
    Future<void>.delayed(const Duration(milliseconds: 350), draft.dispose);
    if (result != null && mounted) {
      setState(() => controller.text = result);
    }
    return result != null;
  }

  Widget _buildFooterNavigation(ColorScheme scheme) {
    final isLastStep = _currentStep == _totalSteps - 1;

    final canGoBack = _currentStep > 0 || widget.onCancel != null;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        if (canGoBack)
          TextButton(
            onPressed: _isSaving ? null : _prevStep,
            child: Text(_currentStep == 0 ? 'Cancel' : 'Back'),
          )
        else
          const SizedBox(width: 48),
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: List.generate(_totalSteps, (index) {
                final active = index == _currentStep;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: active ? 16 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(3),
                    color: active ? scheme.primary : scheme.outlineVariant,
                  ),
                );
              }),
            ),
          ),
        ),
        FilledButton(
          onPressed: _isSaving ? null : _nextStep,
          child: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(isLastStep ? 'Finish' : 'Next'),
        ),
      ],
    );
  }

  void _refresh(VoidCallback fn) => setState(fn);
}
