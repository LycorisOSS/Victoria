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

part 'setup_oauth_overlays.dart';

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

  static const List<({String title, String subtitle, IconData icon})>
  _settingsSections = [
    (
      title: 'Assistant',
      subtitle: 'Language, voice, and your name',
      icon: Icons.person_outline,
    ),
    (
      title: 'Connectivity',
      subtitle: 'Wi-Fi, Bluetooth, Airplane mode',
      icon: Icons.wifi,
    ),
    (
      title: 'Audio',
      subtitle: 'Microphone and speaker',
      icon: Icons.graphic_eq,
    ),
    (
      title: 'AI Engine',
      subtitle: 'Provider and API keys',
      icon: Icons.auto_awesome_outlined,
    ),
    (
      title: 'Voice match',
      subtitle: 'Wake name and 3-step training',
      icon: Icons.record_voice_over_outlined,
    ),
    (
      title: 'Backdrop',
      subtitle: 'Ambient home screen style',
      icon: Icons.wallpaper_outlined,
    ),
    (
      title: 'About device',
      subtitle: 'Daqiao, OS, RAM, CPU, audio & USB',
      icon: Icons.perm_device_information_rounded,
    ),
    (
      title: 'Integration',
      subtitle: 'NAS, Spotify, Smart Home & hosting',
      icon: Icons.extension_outlined,
    ),
    (
      title: 'Display size',
      subtitle: 'Display DPI and font size',
      icon: Icons.format_size_rounded,
    ),
    (
      title: 'System update',
      subtitle: 'Check and install Daqiao updates',
      icon: Icons.system_update_rounded,
    ),
  ];

  static const List<
    ({String code, String locale, String title, String subtitle})
  >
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
  late final AssistantSettings _savedSettings;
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
  bool _isScanningWifi = false;
  bool _isConnectingWifi = false;
  bool _wifiError = false;
  String? _wifiStatus;

  final _nameController = TextEditingController();
  final _geminiKeyController = TextEditingController();
  final _googleClientIdController = TextEditingController();
  final _googleClientSecretController = TextEditingController();
  final _ollamaHostController = TextEditingController(
    text: 'http://localhost:11434/v1',
  );
  final _ollamaModelController = TextEditingController(text: 'qwen2.5:1.5b');
  final _openaiKeyController = TextEditingController();
  final _openaiModelController = TextEditingController(text: 'gpt-4o-mini');
  final _groqKeyController = TextEditingController();
  final _groqModelController = TextEditingController(
    text: 'llama-3.3-70b-versatile',
  );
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
  final _nasShareController = TextEditingController(text: 'daqiao');
  final _nasUserController = TextEditingController(text: 'daqiao');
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
    _savedSettings = loadAssistantSettings();
    _backdropMode = loadBackdropMode();
    _displayScale = loadDisplayScaleConfig();
    _spotifyAlbumWallpaper = loadSpotifyAlbumWallpaper();
    _wakePhrase = loadDisplaySettings().wakePhrase;
    _wakePhraseController.text = _wakePhrase;
    _selectedLanguage = widget.daemonService.language;
    if (_savedSettings.language.isNotEmpty) {
      _selectedLanguage = _savedSettings.guiLanguage;
    }
    if (_savedSettings.llmProvider.isNotEmpty) {
      _selectedEngine = _savedSettings.llmProvider;
    }
    if (_savedSettings.smartHomeProvider.isNotEmpty) {
      _selectedSmartHome = _savedSettings.smartHomeProvider;
    }

    final runtimeName = widget.daemonService.userName ?? '';
    _nameController.text = runtimeName.isNotEmpty
        ? runtimeName
        : _savedSettings.userName;
    _googleClientIdController.text = _savedSettings.googleClientId;
    _openaiModelController.text = _savedSettings.openaiModel;
    _groqModelController.text = _savedSettings.groqModel;
    _ollamaHostController.text = _savedSettings.ollamaEndpoint;
    _ollamaModelController.text = _savedSettings.ollamaModel;
    _haUrlController.text = _savedSettings.haUrl;
    _webhostEnabled = _savedSettings.webhostEnabled;
    _webhostSftpEnabled = _savedSettings.webhostSftpEnabled;
    _webhostDeveloperSshEnabled = _savedSettings.webhostDeveloperSshEnabled;
    _webhostPortController.text = '${_savedSettings.webhostPort}';
    _nasEnabled = _savedSettings.nasEnabled;
    _nasReadOnly = _savedSettings.nasReadOnly;
    _selectedAudioOutput = _savedSettings.audioPlaybackDevice;
    _nasGuestOk = _savedSettings.nasGuestOk;
    _nasShareController.text = _savedSettings.nasShareName;
    _nasUserController.text = _savedSettings.nasUsername;
    _kodiEnabled = _savedSettings.kodiEnabled;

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
        if (_isSaving) {
          _saveTimer?.cancel();
          setState(() {
            _isSaving = false;
            if (!widget.settingsMode) _currentStep = _totalSteps - 1;
          });
        }
        if (widget.settingsMode) {
          final msg = (response['message'] as String? ?? '').trim();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(msg.isNotEmpty ? msg : 'Settings saved.')),
          );
        }
        return;
      }

      final message = response['message'] as String? ?? 'Configuration failed.';
      _saveTimer?.cancel();
      setState(() {
        _isSaving = false;
        _oauthPromptData = null;
      });
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    });
    sw.stop();
    debugPrint(
      '[PERF] SetupWizard initState (${widget.settingsMode ? "settings" : "wizard"}) took ${sw.elapsedMilliseconds}ms',
    );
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
    _googleClientIdController.dispose();
    _googleClientSecretController.dispose();
    _ollamaHostController.dispose();
    _ollamaModelController.dispose();
    _openaiKeyController.dispose();
    _openaiModelController.dispose();
    _groqKeyController.dispose();
    _groqModelController.dispose();
    _haUrlController.dispose();
    _haTokenController.dispose();
    _wifiPasswordController.dispose();

    super.dispose();
  }

  Future<void> _loadDeviceInfo() async {
    if (_loadingDeviceInfo) return;
    if (widget.daemonService.simulate) {
      setState(() {
        _loadingDeviceInfo = false;
        _deviceInfo = const _DeviceAboutInfo(
          model: 'Daqiao Simulator',
          osVersion: 'Linux (Simulated)',
          kernel: 'Simulated',
          cpu: 'Simulated CPU',
          ram: '4.0 GB',
          storage: 'Simulated',
          processes: 'daqiao-daemon, daqiao-brain, soloist (simulated)',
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
      runCmd('pgrep', ['-a', 'daqiao|soloist']),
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
    if (procOut.contains('daqiao-daemon')) procs.add('daqiao-daemon');
    if (procOut.contains('daqiao-brain')) procs.add('daqiao-brain');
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
        audioDevices: audioList.isEmpty
            ? const ['Default system output']
            : audioList,
        usbDevices: usbList.isEmpty
            ? const ['No external USB devices']
            : usbList,
      );
    });
  }

  String _s(String key, String fallback) {
    return AppStrings.get(_selectedLanguage, key, fallback: fallback);
  }

  String _sectionTitle(int index) {
    const keys = [
      'sec_assistant_title',
      'sec_connectivity_title',
      'sec_audio_title',
      'sec_engine_title',
      'sec_voice_match_title',
      'sec_backdrop_title',
      'sec_about_title',
      'integration_title',
      'sec_display_size_title',
      'sec_system_update_title',
    ];
    return _s(keys[index], _settingsSections[index].title);
  }

  String _sectionSubtitle(int index) {
    const keys = [
      'sec_assistant_sub',
      'sec_connectivity_sub',
      'sec_audio_sub',
      'sec_engine_sub',
      'sec_voice_match_sub',
      'sec_backdrop_sub',
      'sec_about_sub',
      'integration_sub',
      'sec_display_size_sub',
      'sec_system_update_sub',
    ];
    return _s(keys[index], _settingsSections[index].subtitle);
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

  void _handleConnectionChanged() {
    if (!mounted) return;
    if (!widget.daemonService.isConnected && _isSaving) {
      _saveTimer?.cancel();
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Daemon disconnected before the configuration saved.'),
        ),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your name to continue.')),
      );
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Daemon not connected; configuration was not saved.'),
        ),
      );
      return;
    }

    setState(() => _isSaving = true);
    final webhostPort = int.tryParse(_webhostPortController.text.trim());
    final clampedWebhostPort = webhostPort?.clamp(1024, 65535);
    final nasShare = _nasShareController.text.trim();
    final nasUser = _nasUserController.text.trim();
    final nasPass = _nasPassController.text.trim();
    final sendWebhost =
        _webhostEnabled ||
        (clampedWebhostPort != null &&
            clampedWebhostPort != _savedSettings.webhostPort);
    final sendNas =
        _nasEnabled ||
        (nasShare.isNotEmpty && nasShare != _savedSettings.nasShareName) ||
        (nasUser.isNotEmpty && nasUser != _savedSettings.nasUsername) ||
        nasPass.isNotEmpty;
    widget.daemonService.updateConfig(
      userName: _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : null,
      language: _selectedLanguage,
      llmProvider: _selectedEngine,
      wakePhrase: _wakePhraseController.text.trim().isNotEmpty
          ? _wakePhraseController.text.trim()
          : null,
      geminiApiKey: _geminiKeyController.text.trim().isNotEmpty
          ? _geminiKeyController.text.trim()
          : null,
      googleClientId: _googleClientIdController.text.trim().isNotEmpty
          ? _googleClientIdController.text.trim()
          : null,
      googleClientSecret: _googleClientSecretController.text.trim().isNotEmpty
          ? _googleClientSecretController.text.trim()
          : null,
      openaiApiKey: _openaiKeyController.text.trim().isNotEmpty
          ? _openaiKeyController.text.trim()
          : null,
      openaiModel: _openaiModelController.text.trim().isNotEmpty
          ? _openaiModelController.text.trim()
          : null,
      groqApiKey: _groqKeyController.text.trim().isNotEmpty
          ? _groqKeyController.text.trim()
          : null,
      groqModel: _groqModelController.text.trim().isNotEmpty
          ? _groqModelController.text.trim()
          : null,
      ollamaEndpoint: _ollamaHostController.text.trim().isNotEmpty
          ? _ollamaHostController.text.trim()
          : null,
      ollamaModel: _ollamaModelController.text.trim().isNotEmpty
          ? _ollamaModelController.text.trim()
          : null,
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No response from the brain; configuration was not saved.',
          ),
        ),
      );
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Daemon not connected')));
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

  Future<void> _scanWifi() async {
    if (!WifiService.isSupported || _isScanningWifi) return;
    if (widget.daemonService.simulate) {
      setState(() {
        _isScanningWifi = false;
        _wifiError = false;
        _wifiNetworks = const [
          WifiNetwork(
            ssid: 'Daqiao-Home',
            signal: 88,
            security: 'WPA2',
            inUse: true,
          ),
          WifiNetwork(ssid: 'Guest-WiFi', signal: 62, security: 'WPA2'),
        ];
        _wifiStatus = null;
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
    if (!mounted) return;
    setState(() {
      _isScanningWifi = false;
      _wifiNetworks = networks;
      if (!hasAdapter) {
        _wifiError = true;
        _wifiStatus = 'No Wi-Fi adapter found.';
      } else if (networks.isEmpty) {
        _wifiStatus = status.isOnline ? status.summary : 'No networks found';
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
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Daemon not connected')));
      return;
    }
    final clientId = _googleClientIdController.text.trim();
    if (clientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter the Google OAuth Client ID first.'),
        ),
      );
      return;
    }
    final secret = _googleClientSecretController.text.trim();
    final nextResponse = widget.daemonService.configResponses.first.timeout(
      const Duration(seconds: 5),
      onTimeout: () => <String, dynamic>{'success': true},
    );
    widget.daemonService.updateConfig(
      googleClientId: clientId,
      googleClientSecret: secret.isNotEmpty ? secret : null,
    );
    final resp = await nextResponse;
    if (!mounted) return;
    if (resp['success'] == true) {
      widget.daemonService.startOAuth('google');
    }
  }

  Future<void> _openSoloistLink(String url) async {
    await Clipboard.setData(ClipboardData(text: url));
    try {
      await Process.start('xdg-open', [url], mode: ProcessStartMode.detached);
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('Copied link: $url')));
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
      title: 'Welcome to Daqiao',
      subtitle: 'Pick your language and name so the assistant knows how to greet you.',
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
      subtitle: 'Select an AI provider and tap ? next to any key to see how to get it.',
    ),
    (
      icon: Icons.record_voice_over_rounded,
      title: 'Teach your voice',
      subtitle: 'Set your wake phrase and teach Daqiao how you pronounce it.',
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
      subtitle: 'Choose what appears on screen while Daqiao is idle.',
    ),
    (
      icon: Icons.check_circle_rounded,
      title: 'You’re all set',
      subtitle: 'Review your setup and start talking to Daqiao.',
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
                const SizedBox(height: 20),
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
                const SizedBox(height: 10),
                Text(
                  meta.subtitle,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 20),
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
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'Connect to the daemon to open Phone Setup.',
                          ),
                        ),
                      );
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
                  FilledButton(
                    onPressed: _isSaving ? null : _saveSettings,
                    child: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(_s('save', 'Save')),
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
                    color: Colors.white,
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
                open == null ? 'Settings' : _settingsSections[open].title,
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
    const badgePalette = [
      Color(0xFFF48FB1),
      Color(0xFFFFB74D),
      Color(0xFFFFD54F),
      Color(0xFF81C784),
      Color(0xFF64B5F6),
      Color(0xFFBA68C8),
      Color(0xFF4DD0E1),
      Color(0xFFB0BEC5),
    ];
    const groupEnds = {3, 5, 6};

    return ListView.builder(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: EdgeInsets.zero,
      itemCount: _settingsSections.length,
      itemBuilder: (context, index) {
        final section = _settingsSections[index];
        final active = !compact && index == selected;
        final badgeColor = badgePalette[index % badgePalette.length];

        final isFirstInGroup = index == 0 || groupEnds.contains(index - 1);
        final isLastInGroup =
            index == _settingsSections.length - 1 || groupEnds.contains(index);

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
                widget.daemonService.setAudioMonitor(index == 2);
                if (index == 6 && _deviceInfo == null) {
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
                                  : Colors.white,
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
    switch (index) {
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
        return _buildBackdropStep();
      case 6:
        return _buildAboutDeviceStep();
      case 7:
        return _buildIntegrationSection();
      case 8:
        return _buildDisplaySizeStep();
      case 9:
        return SystemUpdateView(daemonService: widget.daemonService);
      default:
        return _buildBackdropStep();
    }
  }

  void _applyDisplayScale(DisplayScaleConfig next) {
    setState(() => _displayScale = next);
    saveDisplayScaleConfig(next);
    DisplayScaleScope.maybeNotifierOf(context)?.value = next;
    widget.daemonService.sendConfigUpdate({
      'display_dpi': next.displayDpi,
      'display_scale': double.parse(next.displayScale.toStringAsFixed(2)),
      'font_scale': double.parse(next.fontScale.toStringAsFixed(2)),
    });
  }

  Widget _buildDisplaySizeStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = MediaQuery.of(context);
    final physicalSize = Size(
      media.size.width * media.devicePixelRatio,
      media.size.height * media.devicePixelRatio,
    );
    final autoDpi = DisplayScaleConfig.recommendedDpiForPhysicalSize(
      physicalSize,
    );
    final effectiveDpi = _displayScale.effectiveDpiFor(physicalSize);
    final displayIdx = DisplayScaleConfig.nearestStepIndex(
      DisplayScaleConfig.displayScaleSteps,
      _displayScale.displayScale,
    );
    final fontIdx = DisplayScaleConfig.nearestStepIndex(
      DisplayScaleConfig.fontScaleSteps,
      _displayScale.fontScale,
    );

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Text(
          'Adjust display DPI and text size to fit your screen.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        // Live preview card (Android Display size and text style)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(_displayScale.fontScale),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Preview',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${physicalSize.width.round()}×${physicalSize.height.round()} • $effectiveDpi dpi',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    'Hey Daqiao, what is the weather today?',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    'It is 24°C and partly cloudy outside.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Display size slider
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(6),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Display size',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${DisplayScaleConfig.scaleLabel(_displayScale.displayScale)} ($effectiveDpi dpi)',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.remove_rounded),
                    tooltip: 'Smaller display size',
                    onPressed: displayIdx > 0
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              displayScale: DisplayScaleConfig
                                  .displayScaleSteps[displayIdx - 1],
                            ),
                          )
                        : null,
                  ),
                  Expanded(
                    child: Slider(
                      value: displayIdx.toDouble(),
                      min: 0,
                      max: (DisplayScaleConfig.displayScaleSteps.length - 1)
                          .toDouble(),
                      divisions:
                          DisplayScaleConfig.displayScaleSteps.length - 1,
                      label: DisplayScaleConfig.scaleLabel(
                        _displayScale.displayScale,
                      ),
                      onChanged: (v) {
                        final nextScale =
                            DisplayScaleConfig.displayScaleSteps[v.round()];
                        _applyDisplayScale(
                          _displayScale.copyWith(displayScale: nextScale),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_rounded),
                    tooltip: 'Larger display size',
                    onPressed:
                        displayIdx <
                            DisplayScaleConfig.displayScaleSteps.length - 1
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              displayScale: DisplayScaleConfig
                                  .displayScaleSteps[displayIdx + 1],
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        // Font size slider
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Font size',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${DisplayScaleConfig.scaleLabel(_displayScale.fontScale)} (${(_displayScale.fontScale * 100).round()}%)',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.text_decrease_rounded),
                    tooltip: 'Smaller font size',
                    onPressed: fontIdx > 0
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              fontScale: DisplayScaleConfig
                                  .fontScaleSteps[fontIdx - 1],
                            ),
                          )
                        : null,
                  ),
                  Expanded(
                    child: Slider(
                      value: fontIdx.toDouble(),
                      min: 0,
                      max: (DisplayScaleConfig.fontScaleSteps.length - 1)
                          .toDouble(),
                      divisions: DisplayScaleConfig.fontScaleSteps.length - 1,
                      label: DisplayScaleConfig.scaleLabel(
                        _displayScale.fontScale,
                      ),
                      onChanged: (v) {
                        final nextScale =
                            DisplayScaleConfig.fontScaleSteps[v.round()];
                        _applyDisplayScale(
                          _displayScale.copyWith(fontScale: nextScale),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.text_increase_rounded),
                    tooltip: 'Larger font size',
                    onPressed:
                        fontIdx < DisplayScaleConfig.fontScaleSteps.length - 1
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              fontScale: DisplayScaleConfig
                                  .fontScaleSteps[fontIdx + 1],
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        // Base DPI override presets
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(6),
              topRight: Radius.circular(6),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(20),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Base DPI level',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _displayScale.displayDpi == 0
                        ? 'Auto ($autoDpi dpi)'
                        : '${_displayScale.displayDpi} dpi',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final dpi in DisplayScaleConfig.dpiPresets)
                    ChoiceChip(
                      label: Text(dpi == 0 ? 'Auto ($autoDpi)' : '$dpi dpi'),
                      selected: _displayScale.displayDpi == dpi,
                      onSelected: (_) => _applyDisplayScale(
                        _displayScale.copyWith(displayDpi: dpi),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _displayScale.isDefault
                ? null
                : () => _applyDisplayScale(const DisplayScaleConfig()),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reset settings'),
          ),
        ),
      ],
    );
  }

  Widget _buildAboutDeviceStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_deviceInfo == null && !_loadingDeviceInfo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _deviceInfo == null && !_loadingDeviceInfo) {
          _loadDeviceInfo();
        }
      });
    }
    final info = _deviceInfo;
    final media = widget.daemonService.currentMedia;

    Widget buildGroup(List<({String label, String value})> rows) {
      return Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(i == 0 ? 20 : 6),
                  topRight: Radius.circular(i == 0 ? 20 : 6),
                  bottomLeft: Radius.circular(i == rows.length - 1 ? 20 : 6),
                  bottomRight: Radius.circular(i == rows.length - 1 ? 20 : 6),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rows[i].label,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rows[i].value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (i < rows.length - 1) const SizedBox(height: 2),
          ],
        ],
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              _s('sec_about_title', 'About device'),
              style: theme.textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
            IconButton.filledTonal(
              onPressed: _loadingDeviceInfo ? null : _loadDeviceInfo,
              icon: const Icon(Icons.refresh_rounded),
              tooltip: _s('refresh', 'Refresh'),
            ),
          ],
        ),
        const SizedBox(height: 16),
        buildGroup([
          (
            label: _s('daqiao_status', 'Daqiao status'),
            value: widget.daemonService.connection.value
                ? 'Daemon connected • ${widget.daemonService.language}'
                : 'Daemon disconnected',
          ),
          (
            label: _s('running_processes', 'Running processes'),
            value:
                info?.processes ??
                (_loadingDeviceInfo ? 'Scanning...' : 'Unknown'),
          ),
          (
            label: _s('spotify_integration', 'Spotify integration'),
            value: media.isConfigured
                ? 'Connected${media.deviceName != null ? " (${media.deviceName})" : ""}'
                : 'Not configured',
          ),
        ]),
        const SizedBox(height: 14),
        buildGroup([
          (
            label: _s('device_model', 'Device model'),
            value:
                info?.model ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('os_version', 'OS version'),
            value:
                info?.osVersion ??
                (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('kernel_version', 'Kernel version'),
            value:
                info?.kernel ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('cpu', 'CPU'),
            value: info?.cpu ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('memory_ram', 'Memory (RAM)'),
            value: info?.ram ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('root_storage', 'Root storage'),
            value:
                info?.storage ??
                (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
        ]),
        const SizedBox(height: 14),
        buildGroup([
          (
            label: _s('connected_audio', 'Connected audio devices'),
            value: info != null
                ? info.audioDevices.join('\n')
                : (_loadingDeviceInfo ? 'Scanning ALSA...' : 'Unknown'),
          ),
          (
            label: _s('connected_usb', 'Connected USB devices'),
            value: info != null
                ? info.usbDevices.join('\n')
                : (_loadingDeviceInfo ? 'Scanning USB...' : 'Unknown'),
          ),
        ]),
      ],
    );
  }

  void _saveSettings() {
    if (_nameController.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter your name to continue.')),
      );
      return;
    }
    _saveConfiguration();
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
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text(
                        'Connect to the daemon to open Phone Setup.',
                      ),
                    ),
                  );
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
      children: List.generate(DaqiaoTheme.googleColors.length, (index) {
        return Container(
          margin: const EdgeInsets.only(left: 4),
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: DaqiaoTheme.googleColors[index],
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

  Widget _buildVoiceMatchStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final phraseText = _wakePhraseController.text.trim().isEmpty
        ? _wakePhrase
        : _wakePhraseController.text.trim();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.settingsMode) ...[
            Text(
              'Voice match',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            _s(
              'voice_match_sub',
              'Set your assistant wake name, then say it twice and once in a longer sentence so Daqiao learns how you pronounce it.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _buildInputField(
            controller: _wakePhraseController,
            label: _s('wake_phrase_label', 'Wake phrase (assistant name)'),
            hint: 'hey daqiao',
          ),
          const SizedBox(height: 12),
          _buildSurfaceCard(
            scheme,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (var i = 0; i < _enrollTotal; i++) ...[
                      Expanded(
                        child: Container(
                          height: 5,
                          margin: EdgeInsets.only(
                            right: i < _enrollTotal - 1 ? 6 : 0,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: i < _enrollStep
                                ? DaqiaoTheme.googleGreen
                                : (_wakeEnrolling && i == _enrollStep
                                      ? scheme.primary
                                      : scheme.surfaceContainerHighest),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                if (_enrollDone) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 20,
                        color: DaqiaoTheme.googleGreen,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _s(
                          'voice_match_complete',
                          'Voice match complete for "{phrase}"',
                        ).replaceAll('{phrase}', phraseText),
                        style: theme.textTheme.labelLarge,
                      ),
                    ],
                  ),
                ] else if (_wakeEnrolling && _enrollPrompt.isNotEmpty) ...[
                  Text(
                    _s('voice_match_step', 'Step {step} of {total} — Say:')
                        .replaceAll('{step}', '${_enrollStep + 1}')
                        .replaceAll('{total}', '$_enrollTotal'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '"$_enrollPrompt"',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ] else ...[
                  Text(
                    _s(
                      'voice_match_tap',
                      'Tap below to train "{phrase}" (3 short phrases).',
                    ).replaceAll('{phrase}', phraseText),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (_enrollHeard.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _enrollLearned.isNotEmpty
                        ? _s(
                                'voice_match_learned',
                                'Heard: "{heard}" (learned "{learned}")',
                              )
                              .replaceAll('{heard}', _enrollHeard)
                              .replaceAll('{learned}', _enrollLearned)
                        : _s(
                            'voice_match_heard',
                            'Heard: "{heard}"',
                          ).replaceAll('{heard}', _enrollHeard),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () {
                        if (!widget.daemonService.isConnected) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Connect to the daemon first.'),
                            ),
                          );
                          return;
                        }
                        if (_wakeEnrolling) {
                          widget.daemonService.stopWakeEnroll();
                          setState(() => _wakeEnrolling = false);
                        } else {
                          setState(() {
                            _wakeEnrolling = true;
                            _enrollDone = false;
                            _enrollStep = 0;
                            _enrollHeard = '';
                            _enrollLearned = '';
                          });
                          widget.daemonService.startWakeEnroll(phraseText);
                        }
                      },
                      icon: Icon(
                        _wakeEnrolling ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _wakeEnrolling
                            ? 'Stop'
                            : (_enrollDone
                                  ? _s('retrain', 'Retrain')
                                  : _s(
                                      'start_voice_match',
                                      'Start voice match',
                                    )),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBackdropStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final options = [
      (
        mode: BackdropMode.froggy,
        title: _s('froggy_weather', 'Froggy weather'),
        subtitle: _s('froggy_weather_sub', 'Animated weather frog landscape'),
        icon: Icons.park_outlined,
      ),
      (
        mode: BackdropMode.googleBackdrop,
        title: _s('google_backdrop', 'Google Backdrop'),
        subtitle: _s('google_backdrop_sub', 'Rotating ambient photography'),
        icon: Icons.photo_library_outlined,
      ),
      (
        mode: BackdropMode.minimalDark,
        title: _s('minimal_dark', 'Minimal dark'),
        subtitle: _s(
          'minimal_dark_sub',
          'Clean OLED gradient with clock and status pills',
        ),
        icon: Icons.contrast_outlined,
      ),
    ];

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.settingsMode) ...[
            Text(
              _s('sec_backdrop_title', 'Backdrop'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            _s(
              'backdrop_choose_home',
              'Choose what appears behind the clock on the home screen.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < options.length; i++) ...[
            Builder(
              builder: (context) {
                final opt = options[i];
                final isSelected = _backdropMode == opt.mode;
                final radius = BorderRadius.only(
                  topLeft: Radius.circular(i == 0 ? 20 : 6),
                  topRight: Radius.circular(i == 0 ? 20 : 6),
                  bottomLeft: Radius.circular(i == options.length - 1 ? 20 : 6),
                  bottomRight: Radius.circular(
                    i == options.length - 1 ? 20 : 6,
                  ),
                );
                return Material(
                  color: isSelected
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainer,
                  borderRadius: radius,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      setState(() => _backdropMode = opt.mode);
                      saveBackdropMode(opt.mode);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            opt.icon,
                            size: 22,
                            color: isSelected
                                ? scheme.onSecondaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  opt.title,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: isSelected
                                        ? scheme.onSecondaryContainer
                                        : Colors.white,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  opt.subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: isSelected
                                        ? scheme.onSecondaryContainer
                                              .withValues(alpha: 0.78)
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isSelected)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: scheme.onSecondaryContainer,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (i < options.length - 1) const SizedBox(height: 2),
          ],
        ],
      ),
    );
  }

  Widget _buildFinishStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle_outline, size: 56, color: scheme.primary),
          const SizedBox(height: 16),
          Text(
            'Setup finished. Enjoy!',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Say "$_wakePhrase" to start.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLanguageStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _s('choose_language', 'Choose assistant language'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _s(
              'choose_language_sub',
              'Sets the speech recognition and voice model.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          for (var i = 0; i < _languageOptions.length; i++) ...[
            _LanguageRow(
              title: _languageOptions[i].title,
              subtitle: _languageOptions[i].subtitle,
              selected: _selectedLanguage.startsWith(_languageOptions[i].code),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(i == 0 ? 20 : 6),
                topRight: Radius.circular(i == 0 ? 20 : 6),
                bottomLeft: Radius.circular(
                  i == _languageOptions.length - 1 ? 20 : 6,
                ),
                bottomRight: Radius.circular(
                  i == _languageOptions.length - 1 ? 20 : 6,
                ),
              ),
              onTap: () {
                final loc = _languageOptions[i].locale;
                setState(() => _selectedLanguage = loc);
                widget.daemonService.setLanguage(loc);
              },
            ),
            if (i < _languageOptions.length - 1) const SizedBox(height: 2),
          ],
          const SizedBox(height: 14),
          _buildInputField(
            controller: _nameController,
            label: _s('your_name', 'Your name *'),
            hint: _s('enter_your_name', 'Enter your name'),
          ),
        ],
      ),
    );
  }

  Widget _buildWifiStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!WifiService.isSupported) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Wi-Fi',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Network scanning is not available on this device.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          _buildSurfaceCard(
            scheme,
            child: Text(
              'Preconfigure Wi-Fi with the image builder, or run nmcli on '
              'the appliance.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 360;
        final listBox = _wifiNetworks.isEmpty
            ? Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: Text(
                    _isScanningWifi
                        ? 'Scanning for networks...'
                        : 'No networks',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            : ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: _wifiNetworks.length,
                itemBuilder: (context, index) {
                  final network = _wifiNetworks[index];
                  final selected = _selectedWifi?.ssid == network.ssid;
                  final radius = BorderRadius.only(
                    topLeft: Radius.circular(index == 0 ? 20 : 6),
                    topRight: Radius.circular(index == 0 ? 20 : 6),
                    bottomLeft: Radius.circular(
                      index == _wifiNetworks.length - 1 ? 20 : 6,
                    ),
                    bottomRight: Radius.circular(
                      index == _wifiNetworks.length - 1 ? 20 : 6,
                    ),
                  );
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: index == _wifiNetworks.length - 1 ? 0 : 2,
                    ),
                    child: Material(
                      color: selected
                          ? scheme.secondaryContainer
                          : scheme.surfaceContainer,
                      borderRadius: radius,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () async {
                          _selectWifi(network);
                          if (widget.settingsMode) {
                            var confirmed = true;
                            if (!network.isOpen) {
                              confirmed = await _openEditPreferenceDialog(
                                controller: _wifiPasswordController,
                                title: network.ssid,
                                hint: 'Wi-Fi password',
                                obscureText: true,
                              );
                            }
                            if (mounted &&
                                confirmed &&
                                (network.isOpen ||
                                    _wifiPasswordController.text.isNotEmpty)) {
                              _connectWifi();
                            }
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                wifiSignalIcon(network.signal),
                                size: 20,
                                color: selected
                                    ? scheme.onSecondaryContainer
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      network.ssid,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            color: selected
                                                ? scheme.onSecondaryContainer
                                                : Colors.white,
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    Text(
                                      network.isOpen ? 'Open' : 'Secured',
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: selected
                                                ? scheme.onSecondaryContainer
                                                      .withValues(alpha: 0.78)
                                                : scheme.onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                              if (selected)
                                Icon(
                                  Icons.check_circle,
                                  size: 20,
                                  color: scheme.onSecondaryContainer,
                                )
                              else if (!network.isOpen)
                                Icon(
                                  Icons.lock_outline,
                                  size: 18,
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

        final headerCard = Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Nearby networks',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _wifiStatus ?? 'Tap Scan to list nearby networks.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _wifiError
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonalIcon(
                onPressed: _isScanningWifi ? null : _scanWifi,
                icon: _isScanningWifi
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_isScanningWifi ? 'Scanning' : 'Scan'),
              ),
            ],
          ),
        );

        final selectedControls = (!widget.settingsMode && _selectedWifi != null)
            ? <Widget>[
                const SizedBox(height: 8),
                if (!_selectedWifi!.isOpen)
                  _buildInputField(
                    controller: _wifiPasswordController,
                    label: 'Password',
                    obscureText: true,
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _isConnectingWifi ? null : _connectWifi,
                  icon: _isConnectingWifi
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi, size: 18),
                  label: Text(_isConnectingWifi ? 'Connecting' : 'Connect'),
                ),
              ]
            : const <Widget>[];

        if (compact) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Wi-Fi',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Connect the appliance to a network.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                headerCard,
                const SizedBox(height: 12),
                SizedBox(height: 120, child: listBox),
                ...selectedControls,
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Wi-Fi',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Connect the appliance to a network.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            headerCard,
            const SizedBox(height: 12),
            Expanded(child: listBox),
            ...selectedControls,
          ],
        );
      },
    );
  }

  Widget _buildAudioCalibrationStep() {
    if (!_audioOutputsLoaded) {
      _audioOutputsLoaded = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadAudioOutputs();
      });
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (!widget.settingsMode) ...[
          Text(
            'Audio calibration',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          _s(
            'audio_calibration_sub',
            'Check microphone input and test speaker playback.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(6),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.mic_none_rounded,
                    size: 20,
                    color: DaqiaoTheme.googleGreen,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _s('microphone_level', 'Microphone level'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'Live VU',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<
                ({double level, bool isVirtual, bool unavailable})
              >(
                valueListenable: _audioLevelNotifier,
                builder: (context, audio, _) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: audio.level,
                          minHeight: 8,
                          backgroundColor: scheme.surfaceContainerLowest,
                          color: DaqiaoTheme.googleGreen,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ValueListenableBuilder<bool>(
                        valueListenable: widget.daemonService.connection,
                        builder: (context, connected, _) {
                          if (!connected) {
                            return Text(
                              'Daemon not connected; calibration is unavailable.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.error,
                              ),
                            );
                          }
                          if (audio.unavailable) {
                            return Text(
                              'No microphone detected; audio input is unavailable.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.error,
                              ),
                            );
                          }
                          if (audio.isVirtual) {
                            return Text(
                              'No microphone detected; level is simulated.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.error,
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        },
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(6),
            topRight: Radius.circular(6),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _testSpeaker,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: Row(
                children: [
                  Icon(
                    Icons.volume_up_outlined,
                    size: 20,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isTestingSpeaker
                              ? _s('speaking', 'Speaking...')
                              : _s('test_speaker', 'Test speaker'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          _s(
                            'test_speaker_sub',
                            'Play a sample phrase on the audio output',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isTestingSpeaker)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 22,
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.speaker_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _s('audio_output', 'Audio output'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          _s(
                            'audio_output_sub',
                            'Select which speaker card plays audio',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _loadAudioOutputs,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    tooltip: _s('refresh', 'Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in _audioOutputOptions)
                    ChoiceChip(
                      label: Text(opt.label),
                      selected: _selectedAudioOutput == opt.value,
                      onSelected: (_) {
                        setState(() => _selectedAudioOutput = opt.value);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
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
        ['-l'],
        timeout: const Duration(seconds: 4),
      );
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
      ['radio', 'wifi', enabled ? 'on' : 'off'],
      timeout: const Duration(seconds: 4),
    );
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
      [enabled ? 'unblock' : 'block', 'bluetooth'],
      timeout: const Duration(seconds: 4),
    );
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
        ['--timeout', '4', 'scan', 'on'],
        timeout: const Duration(seconds: 6),
      );
      final results = await Future.wait<ProcessResult?>([
        runProcessWithTimeout(
          'bluetoothctl',
          ['devices'],
          timeout: const Duration(seconds: 4),
        ),
        runProcessWithTimeout(
          'bluetoothctl',
          ['devices', 'Connected'],
          timeout: const Duration(seconds: 4),
        ),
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
        ['pair', mac],
        timeout: const Duration(seconds: 8),
      );
      await runProcessWithTimeout(
        'bluetoothctl',
        ['trust', mac],
        timeout: const Duration(seconds: 4),
      );
    }
    final res = await runProcessWithTimeout(
      'bluetoothctl',
      [currentlyConnected ? 'disconnect' : 'connect', mac],
      timeout: const Duration(seconds: 6),
    );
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

  Widget _buildConnectivityStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (_connectivitySubmenu == 'wifi') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => setState(() => _connectivitySubmenu = null),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back to Connectivity',
              ),
              const SizedBox(width: 12),
              Text(
                'Wi-Fi',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            child: SwitchListTile(
              value: _wifiEnabled && !_airplaneMode,
              onChanged: _airplaneMode ? null : _toggleWifi,
              title: const Text('Use Wi-Fi'),
              subtitle: Text(
                _airplaneMode
                    ? 'Disabled while Airplane mode is on'
                    : (_wifiEnabled ? 'On' : 'Off'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_wifiEnabled && !_airplaneMode)
            Expanded(child: _buildWifiStep())
          else
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: Text(
                    _airplaneMode
                        ? 'Turn off Airplane mode to use Wi-Fi'
                        : 'Turn on Wi-Fi to see available networks',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    if (_connectivitySubmenu == 'bluetooth') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => setState(() => _connectivitySubmenu = null),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back to Connectivity',
              ),
              const SizedBox(width: 12),
              Text(
                'Bluetooth',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed:
                    (_airplaneMode || !_bluetoothEnabled || _isScanningBt)
                    ? null
                    : _scanBluetooth,
                icon: _isScanningBt
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_isScanningBt ? 'Scanning' : 'Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            child: SwitchListTile(
              value: _bluetoothEnabled && !_airplaneMode,
              onChanged: _airplaneMode ? null : _toggleBluetooth,
              title: const Text('Use Bluetooth'),
              subtitle: Text(
                _airplaneMode
                    ? 'Disabled while Airplane mode is on'
                    : (_bluetoothEnabled ? 'On' : 'Off'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: (!_bluetoothEnabled || _airplaneMode)
                ? Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Center(
                      child: Text(
                        _airplaneMode
                            ? 'Turn off Airplane mode to use Bluetooth'
                            : 'Turn on Bluetooth to manage devices',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : _btDevices.isEmpty
                ? Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Center(
                      child: Text(
                        _isScanningBt
                            ? 'Scanning Bluetooth devices...'
                            : (_btError ?? 'No Bluetooth devices found'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: _btError != null
                              ? scheme.error
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    itemCount: _btDevices.length,
                    itemBuilder: (context, idx) {
                      final dev = _btDevices[idx];
                      final radius = BorderRadius.only(
                        topLeft: Radius.circular(idx == 0 ? 20 : 6),
                        topRight: Radius.circular(idx == 0 ? 20 : 6),
                        bottomLeft: Radius.circular(
                          idx == _btDevices.length - 1 ? 20 : 6,
                        ),
                        bottomRight: Radius.circular(
                          idx == _btDevices.length - 1 ? 20 : 6,
                        ),
                      );
                      return Padding(
                        padding: EdgeInsets.only(
                          bottom: idx == _btDevices.length - 1 ? 0 : 2,
                        ),
                        child: Material(
                          color: dev.connected
                              ? scheme.secondaryContainer
                              : scheme.surfaceContainer,
                          borderRadius: radius,
                          clipBehavior: Clip.antiAlias,
                          child: InkWell(
                            onTap: () =>
                                _toggleBtConnect(dev.mac, dev.connected),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 14,
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    dev.connected
                                        ? Icons.bluetooth_connected_rounded
                                        : Icons.bluetooth_rounded,
                                    color: dev.connected
                                        ? scheme.onSecondaryContainer
                                        : scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          dev.name,
                                          style: theme.textTheme.titleSmall
                                              ?.copyWith(
                                                color: dev.connected
                                                    ? scheme
                                                          .onSecondaryContainer
                                                    : Colors.white,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                        Text(
                                          dev.connected
                                              ? 'Connected • ${dev.mac}'
                                              : dev.mac,
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(
                                                color: dev.connected
                                                    ? scheme
                                                          .onSecondaryContainer
                                                          .withValues(
                                                            alpha: 0.78,
                                                          )
                                                    : scheme.onSurfaceVariant,
                                              ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ],
      );
    }

    Widget buildToggleRow({
      required IconData icon,
      required String title,
      required String subtitle,
      required bool value,
      required ValueChanged<bool>? onChanged,
      VoidCallback? onTapTitle,
      required BorderRadius radius,
    }) {
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTapTitle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 22, color: scheme.onSurfaceVariant),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onTapTitle != null) ...[
                  Container(
                    width: 1,
                    height: 28,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ],
                Switch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        buildToggleRow(
          icon: Icons.wifi_rounded,
          title: _s('wifi', 'Wi-Fi'),
          subtitle: _airplaneMode
              ? _s('disabled_by_airplane', 'Disabled by Airplane mode')
              : (_wifiEnabled
                    ? (_selectedWifi?.ssid ??
                          _s('on_tap_configure', 'On • Tap to configure'))
                    : _s('state_off', 'Off')),
          value: _wifiEnabled && !_airplaneMode,
          onChanged: _airplaneMode ? null : _toggleWifi,
          onTapTitle: () {
            setState(() => _connectivitySubmenu = 'wifi');
            if (_wifiEnabled && !_airplaneMode && _wifiNetworks.isEmpty) {
              _scanWifi();
            }
          },
          radius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(6),
          ),
        ),
        const SizedBox(height: 2),
        buildToggleRow(
          icon: Icons.bluetooth_rounded,
          title: _s('bluetooth', 'Bluetooth'),
          subtitle: _airplaneMode
              ? _s('disabled_by_airplane', 'Disabled by Airplane mode')
              : (_bluetoothEnabled
                    ? _s('on_tap_manage', 'On • Tap to manage devices')
                    : _s('state_off', 'Off')),
          value: _bluetoothEnabled && !_airplaneMode,
          onChanged: _airplaneMode ? null : _toggleBluetooth,
          onTapTitle: () {
            setState(() => _connectivitySubmenu = 'bluetooth');
            if (_bluetoothEnabled && !_airplaneMode) {
              _scanBluetooth();
            }
          },
          radius: const BorderRadius.all(Radius.circular(6)),
        ),
        const SizedBox(height: 2),
        buildToggleRow(
          icon: Icons.airplanemode_active_rounded,
          title: _s('airplane_mode', 'Airplane mode'),
          subtitle: _airplaneMode
              ? _s('airplane_on_sub', 'On • Wi-Fi & Bluetooth disabled')
              : _s('state_off', 'Off'),
          value: _airplaneMode,
          onChanged: _toggleAirplaneMode,
          radius: const BorderRadius.only(
            topLeft: Radius.circular(6),
            topRight: Radius.circular(6),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(20),
          ),
        ),
      ],
    );
  }

  Widget _buildEngineStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _s('ai_engine_header', 'AI assistant engine'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _s('ai_engine_sub', 'Select the speech and reasoning provider.'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _buildEngineList(theme, scheme),
          const SizedBox(height: 14),
          if (_selectedEngine == 'gemini') ...[
            _buildInputField(
              controller: _geminiKeyController,
              label: _s('gemini_api_key', 'Gemini API Key'),
              hint: _savedSettings.hasGeminiApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : _s('from_google_ai_studio', 'From Google AI Studio'),
              obscureText: true,
              helpKey: 'gemini',
            ),
            const SizedBox(height: 10),
            Text(
              _s('or_google_oauth', 'Or sign in with a Google OAuth client:'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _googleClientIdController,
              label: _s('google_oauth_client_id', 'Google OAuth Client ID'),
              hint: 'TV and Limited Input client',
              helpKey: 'google_oauth',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _googleClientSecretController,
              label: _s(
                'google_oauth_client_secret',
                'Google OAuth Client Secret',
              ),
              hint: _savedSettings.hasGoogleClientSecret
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : null,
              obscureText: true,
              helpKey: 'google_oauth',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _startGoogleOAuth,
              icon: const Icon(Icons.login, size: 18),
              label: Text(_s('sign_in_google', 'Sign in with Google')),
            ),
          ] else if (_selectedEngine == 'local') ...[
            _buildInputField(
              controller: _ollamaHostController,
              label: _s('ollama_endpoint', 'Ollama endpoint'),
              hint: 'http://localhost:11434/v1',
              helpKey: 'ollama',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _ollamaModelController,
              label: _s('ollama_model', 'Ollama model'),
              hint: 'qwen2.5:1.5b',
            ),
          ] else if (_selectedEngine == 'openai') ...[
            _buildInputField(
              controller: _openaiKeyController,
              label: _s('openai_api_key', 'OpenAI API Key'),
              hint: _savedSettings.hasOpenAiApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : 'sk-...',
              obscureText: true,
              helpKey: 'openai',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _openaiModelController,
              label: _s('model_label', 'Model'),
              hint: 'gpt-4o-mini',
            ),
          ] else if (_selectedEngine == 'groq') ...[
            _buildInputField(
              controller: _groqKeyController,
              label: _s('groq_api_key', 'Groq API Key'),
              hint: _savedSettings.hasGroqApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : 'gsk_...',
              obscureText: true,
              helpKey: 'groq',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _groqModelController,
              label: _s('model_label', 'Model'),
              hint: 'llama-3.3-70b-versatile',
            ),
          ] else ...[
            Text(
              '${_selectedEngine.toUpperCase()} is configured in daqiao.toml. '
              'Edit the file to change its key or model.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEngineList(ThemeData theme, ColorScheme scheme) {
    final engines = [
      (
        value: 'gemini',
        label: 'Google Gemini',
        subtitle: _s('gemini_sub', 'Gemini Live & cloud reasoning'),
        icon: Icons.auto_awesome,
      ),
      (
        value: 'local',
        label: 'Ollama',
        subtitle: _s('ollama_sub', 'Local on-device or LAN LLM'),
        icon: Icons.memory,
      ),
      (
        value: 'openai',
        label: 'OpenAI',
        subtitle: _s('openai_sub', 'OpenAI API models'),
        icon: Icons.hub_outlined,
      ),
      (
        value: 'groq',
        label: 'Groq',
        subtitle: _s('groq_sub', 'Fast Groq inference'),
        icon: Icons.bolt_outlined,
      ),
    ];
    return Column(
      children: [
        for (var i = 0; i < engines.length; i++) ...[
          Builder(
            builder: (context) {
              final eng = engines[i];
              final selected = _selectedEngine == eng.value;
              final radius = BorderRadius.only(
                topLeft: Radius.circular(i == 0 ? 20 : 6),
                topRight: Radius.circular(i == 0 ? 20 : 6),
                bottomLeft: Radius.circular(i == engines.length - 1 ? 20 : 6),
                bottomRight: Radius.circular(i == engines.length - 1 ? 20 : 6),
              );
              return Material(
                color: selected
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainer,
                borderRadius: radius,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => setState(() => _selectedEngine = eng.value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          eng.icon,
                          size: 20,
                          color: selected
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                eng.label,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: selected
                                      ? scheme.onSecondaryContainer
                                      : Colors.white,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                eng.subtitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: selected
                                      ? scheme.onSecondaryContainer.withValues(
                                          alpha: 0.78,
                                        )
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (selected)
                          Icon(
                            Icons.check_circle,
                            size: 20,
                            color: scheme.onSecondaryContainer,
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
          if (i < engines.length - 1) const SizedBox(height: 2),
        ],
      ],
    );
  }

  List<Widget> _buildHomeAssistantGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: _selectedSmartHome == 'homeassistant'
              ? _groupTopRadius
              : _groupFullRadius,
        ),
        child: Row(
          children: [
            Icon(Icons.home_outlined, size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _s('smart_home_provider', 'Smart home provider'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    _selectedSmartHome == 'homeassistant'
                        ? 'Home Assistant'
                        : _selectedSmartHome,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (_selectedSmartHome == 'homeassistant') ...[
        const SizedBox(height: 2),
        _buildInputField(
          controller: _haUrlController,
          label: _s('ha_url', 'Home Assistant URL'),
          hint: 'http://localhost:8123',
          borderRadius: _groupMidRadius,
        ),
        const SizedBox(height: 2),
        _buildInputField(
          controller: _haTokenController,
          label: _s('access_token', 'Access token'),
          hint: _savedSettings.hasHaToken
              ? _s('configured_keep', 'Configured; leave blank to keep')
              : null,
          obscureText: true,
          borderRadius: _groupBottomRadius,
          helpKey: 'ha_token',
        ),
      ],
    ];
  }

  List<Widget> _buildDocumentsGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.daemonService.importDocuments,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.usb_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _s('import_usb', 'Import from USB'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        _s(
                          'import_usb_sub',
                          'Import PDF, DOCX, or text files from a USB drive',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) =>
                DocumentViewerSheet(daemonService: widget.daemonService),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _s('documents_title', 'Documents'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        _s(
                          'documents_view_sub',
                          'Read imported PDF, DOCX, or text files',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildServicesStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.settingsMode) ...[
            Text(
              'Media',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
          ],
          ..._buildHomeAssistantGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildSpotifyGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildDocumentsGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildWebhostGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildNasGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildKodiGroup(theme, scheme),
        ],
      ),
    );
  }

  bool _canApplyToggle() {
    if (widget.daemonService.isConnected || widget.daemonService.simulate) {
      return true;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not connected to daemon; setting was not changed.'),
        ),
      );
    }
    return false;
  }

  void _applyWebhostSettings() {
    final port = int.tryParse(_webhostPortController.text.trim()) ?? 8080;
    widget.daemonService.updateConfig(
      webhostEnabled: _webhostEnabled,
      webhostPort: port.clamp(1024, 65535),
      webhostSftpEnabled: _webhostSftpEnabled,
      webhostDeveloperSshEnabled: _webhostDeveloperSshEnabled,
    );
  }

  static const _groupTopRadius = BorderRadius.vertical(
    top: Radius.circular(20),
    bottom: Radius.circular(6),
  );
  static const _groupMidRadius = BorderRadius.all(Radius.circular(6));
  static const _groupBottomRadius = BorderRadius.vertical(
    top: Radius.circular(6),
    bottom: Radius.circular(20),
  );
  static const _groupFullRadius = BorderRadius.all(Radius.circular(20));

  static String _formatDownloadRate(int bps) {
    if (bps >= 1024 * 1024) {
      return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bps >= 1024) {
      return '${(bps / 1024).toStringAsFixed(0)} KB/s';
    }
    return '$bps B/s';
  }

  List<Widget> _buildSpotifyGroup(ThemeData theme, ColorScheme scheme) {
    final isDownloading = _soloistDownloadState == 'downloading';
    final isInstalled = _soloistDownloadState == 'installed';
    final hasConfiguredSpotify =
        !_spotifyResetPending &&
        (_savedSettings.hasSpotifySoloistApiKey ||
            _savedSettings.hasSpotifyWebApi ||
            widget.daemonService.currentMedia.isConfigured);
    String downloadSubtitle;
    if (isDownloading) {
      final pctText = _soloistDownloadProgress > 0
          ? '$_soloistDownloadProgress%'
          : '...';
      final rateText = _soloistDownloadSpeedBps > 0
          ? ' • ${_formatDownloadRate(_soloistDownloadSpeedBps)}'
          : '';
      downloadSubtitle = 'Downloading Soloist... $pctText$rateText';
    } else if (_soloistDownloadMessage.isNotEmpty) {
      downloadSubtitle = _soloistDownloadMessage;
    } else if (isInstalled) {
      downloadSubtitle = _s('soloist_installed', 'Installed');
    } else {
      downloadSubtitle = _s(
        'soloist_required_note',
        'Soloist must be installed for Spotify to work',
      );
    }

    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupTopRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (isDownloading || isInstalled)
              ? null
              : () {
                  if (!widget.daemonService.isConnected) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Connect to the daemon to download Soloist.',
                        ),
                      ),
                    );
                    return;
                  }
                  setState(() {
                    _soloistDownloadState = 'downloading';
                    _soloistDownloadProgress = 0;
                    _soloistDownloadSpeedBps = 0;
                    _soloistDownloadMessage = 'Downloading Soloist...';
                  });
                  widget.daemonService.downloadBinary('soloist');
                },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  isInstalled
                      ? Icons.check_circle_outline_rounded
                      : Icons.download_rounded,
                  size: 20,
                  color: isInstalled
                      ? DaqiaoTheme.googleGreen
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _s('download_soloist', 'Download Soloist'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        downloadSubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isDownloading)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      value: _soloistDownloadProgress > 0
                          ? _soloistDownloadProgress / 100.0
                          : null,
                      strokeWidth: 2,
                    ),
                  )
                else if (!isInstalled)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupMidRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _spotifyAlbumWallpaper,
          onChanged: (value) {
            setState(() => _spotifyAlbumWallpaper = value);
            saveSpotifyAlbumWallpaper(value);
          },
          secondary: Icon(
            Icons.album_outlined,
            size: 20,
            color: DaqiaoTheme.googleGreen,
          ),
          title: Text(_s('spotify_album_wallpaper', 'Album art wallpaper')),
          subtitle: Text(
            _s(
              'spotify_album_wallpaper_sub',
              'Show playing album cover on home screen',
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: hasConfiguredSpotify
            ? _groupMidRadius
            : _groupBottomRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (!widget.daemonService.isConnected) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Connect to the daemon to configure Spotify.'),
                ),
              );
              return;
            }
            widget.daemonService.startSetupPortal(page: 'spotify');
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.qr_code_2_rounded,
                  size: 20,
                  color: DaqiaoTheme.googleGreen,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasConfiguredSpotify
                            ? _s('repair_spotify', 'Re-pair Spotify')
                            : _s('configure_spotify', 'Configure Spotify'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        hasConfiguredSpotify
                            ? 'Configured • Scan QR on phone to update'
                            : 'Scan QR on phone to link Soloist and Web API',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
      if (hasConfiguredSpotify) ...[
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              if (!widget.daemonService.isConnected) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Connect to the daemon to reset Spotify.'),
                  ),
                );
                return;
              }
              widget.daemonService.updateConfig(
                spotifySoloistApiKey: '',
                spotifyClientId: '',
                spotifyClientSecret: '',
                spotifyRefreshToken: '',
              );
              setState(() => _spotifyResetPending = true);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Spotify configuration cleared.')),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: scheme.error,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('reset_spotify', 'Delete / reset Spotify'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  void _applyNasSettings() {
    final pass = _nasPassController.text.trim();
    final share = _nasShareController.text.trim();
    widget.daemonService.updateConfig(
      nasEnabled: _nasEnabled,
      nasShareName: share.isNotEmpty ? share : null,
      nasReadOnly: _nasReadOnly,
      nasGuestOk: _nasGuestOk,
      nasUsername: _nasUserController.text.trim(),
      nasPassword: pass.isNotEmpty ? pass : null,
    );
  }

  List<Widget> _buildWebhostGroup(ThemeData theme, ColorScheme scheme) {
    final expanded =
        _webhostEnabled || _webhostSftpEnabled || _webhostDeveloperSshEnabled;
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupTopRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _webhostEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            setState(() => _webhostEnabled = val);
            _applyWebhostSettings();
          },
          secondary: Icon(
            Icons.language_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(_s('webhost_title', 'Web Hosting')),
          subtitle: Text(
            _s(
              'webhost_subtitle',
              'Host static files from /srv/daqiao/www/html (disabled by default)',
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupMidRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _webhostSftpEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            setState(() => _webhostSftpEnabled = val);
            _applyWebhostSettings();
          },
          secondary: Icon(
            Icons.upload_file_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(
            _s('webhost_sftp_enable', 'SFTP deploy (chrooted webhost)'),
          ),
          subtitle: Text(
            _s(
              'webhost_sftp_sub',
              'Allow sftp/rsync to /srv/daqiao/www without shell access',
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: expanded ? _groupMidRadius : _groupBottomRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _webhostDeveloperSshEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            setState(() => _webhostDeveloperSshEnabled = val);
            _applyWebhostSettings();
          },
          secondary: Icon(
            Icons.terminal_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(
            _s('webhost_dev_ssh_enable', 'Developer SSH (daqiao shell)'),
          ),
          subtitle: Text(
            _s(
              'webhost_dev_ssh_sub',
              'Key-only SSH shell access for custom apps',
            ),
          ),
        ),
      ),
      if (expanded) ...[
        const SizedBox(height: 2),
        _buildInputField(
          controller: _webhostPortController,
          label: _s('webhost_port', 'Port'),
          hint: '8080',
          borderRadius: _groupMidRadius,
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.daemonService.startSetupPortal(page: 'webhost'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.vpn_key_outlined,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _s('webhost_ssh_key', 'SSH public key'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          _savedSettings.webhostSshPublicKey.isNotEmpty
                              ? 'Configured • Manage via phone setup portal'
                              : 'Configure via phone setup portal',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.qr_code_2_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _applyWebhostSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.save_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('apply_btn', 'Apply'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.daemonService.startSetupPortal(page: 'webhost'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.qr_code_2_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('setup_via_phone', 'Phone Setup'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildNasGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _nasEnabled ? _groupTopRadius : _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _nasEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            setState(() => _nasEnabled = val);
            _applyNasSettings();
          },
          secondary: Icon(
            Icons.dns_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(_s('nas_title', 'Network Storage (NAS)')),
          subtitle: Text(
            _s(
              'nas_subtitle',
              'Share /srv/daqiao/nas over SMB/CIFS (disabled by default)',
            ),
          ),
        ),
      ),
      if (_nasEnabled) ...[
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            value: _nasReadOnly,
            onChanged: (val) {
              if (!_canApplyToggle()) return;
              setState(() => _nasReadOnly = val);
              _applyNasSettings();
            },
            secondary: Icon(
              Icons.lock_outline_rounded,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            title: Text(_s('nas_read_only', 'Read-only share')),
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            value: _nasGuestOk,
            onChanged: (val) {
              if (!_canApplyToggle()) return;
              setState(() => _nasGuestOk = val);
              _applyNasSettings();
            },
            secondary: Icon(
              Icons.group_outlined,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            title: Text(_s('nas_guest_ok', 'Allow guest access')),
          ),
        ),
        const SizedBox(height: 2),
        _buildInputField(
          controller: _nasShareController,
          label: _s('nas_share_name', 'Share name'),
          hint: 'daqiao',
          borderRadius: _groupMidRadius,
        ),
        if (!_nasGuestOk) ...[
          const SizedBox(height: 2),
          _buildInputField(
            controller: _nasUserController,
            label: _s('nas_username', 'Username'),
            hint: 'daqiao',
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          _buildInputField(
            controller: _nasPassController,
            label: _s('nas_password', 'Password'),
            obscureText: true,
            borderRadius: _groupMidRadius,
          ),
        ],
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _applyNasSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.save_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('apply_btn', 'Apply'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildKodiGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _kodiEnabled ? _groupTopRadius : _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _kodiEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            setState(() => _kodiEnabled = val);
            widget.daemonService.updateConfig(kodiEnabled: val);
          },
          secondary: Icon(
            Icons.tv_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(_s('kodi_title', 'Kodi')),
          subtitle: Text(
            _s(
              'kodi_subtitle',
              'Show Kodi launcher on home screen (disabled by default)',
            ),
          ),
        ),
      ),
      if (_kodiEnabled) ...[
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.daemonService.sendKodiCommand('launch'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('kodi_launch', 'Launch Kodi'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _buildIntegrationSection() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (_integrationSubpage != null) {
      final List<Widget> subContent;
      switch (_integrationSubpage) {
        case 'spotify':
          subContent = _buildSpotifyGroup(theme, scheme);
          break;
        case 'homeassistant':
          subContent = _buildHomeAssistantGroup(theme, scheme);
          break;
        case 'documents':
          subContent = _buildDocumentsGroup(theme, scheme);
          break;
        case 'nas':
          subContent = _buildNasGroup(theme, scheme);
          break;
        case 'kodi':
          subContent = _buildKodiGroup(theme, scheme);
          break;
        case 'webhost':
        default:
          subContent = _buildWebhostGroup(theme, scheme);
          break;
      }

      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Material(
              color: scheme.surfaceContainer,
              borderRadius: _groupFullRadius,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => setState(() => _integrationSubpage = null),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.arrow_back_rounded,
                        size: 20,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        _s('integration_title', 'Integration'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            ...subContent,
          ],
        ),
      );
    }

    Widget menuRow({
      required String id,
      required IconData icon,
      required Color iconColor,
      required String title,
      required String subtitle,
      required BorderRadius borderRadius,
    }) {
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _integrationSubpage = id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 22, color: iconColor),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _s('integration_title', 'Integration'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _s('integration_sub', 'NAS, Spotify, and page hosting'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          menuRow(
            id: 'spotify',
            icon: Icons.music_note_outlined,
            iconColor: DaqiaoTheme.googleGreen,
            title: _s('spotify', 'Spotify'),
            subtitle: _s(
              'integration_spotify_sub',
              'Soloist and Spotify Connect',
            ),
            borderRadius: _groupTopRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'nas',
            icon: Icons.dns_outlined,
            iconColor: scheme.onSurfaceVariant,
            title: _s('nas_title', 'Network Storage (NAS)'),
            subtitle: _s('integration_nas_sub', 'SMB network file sharing'),
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'webhost',
            icon: Icons.language_rounded,
            iconColor: scheme.onSurfaceVariant,
            title: _s('integration_webhost_title', 'Page hosting'),
            subtitle: _s(
              'integration_webhost_sub',
              'Static site, SFTP, and SSH',
            ),
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'homeassistant',
            icon: Icons.home_outlined,
            iconColor: scheme.onSurfaceVariant,
            title: _s('smart_home_provider', 'Smart home'),
            subtitle: 'Home Assistant',
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'documents',
            icon: Icons.description_outlined,
            iconColor: scheme.onSurfaceVariant,
            title: _s('documents_title', 'Documents'),
            subtitle: _s(
              'documents_view_sub',
              'Import from USB and read documents',
            ),
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'kodi',
            icon: Icons.tv_rounded,
            iconColor: scheme.onSurfaceVariant,
            title: _s('kodi_title', 'Kodi'),
            subtitle: _s('integration_kodi_sub', 'DRM media center'),
            borderRadius: _groupBottomRadius,
          ),
        ],
      ),
    );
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
        '2. Pull a model (e.g. ollama pull qwen2.5:1.5b).',
        '3. Keep http://localhost:11434/v1 or enter your LAN server URL.',
      ],
      url: 'https://ollama.com/download',
    ),
    'ha_token': (
      title: 'Get a Home Assistant token',
      steps: [
        '1. Open your Home Assistant web UI and tap your profile.',
        '2. Scroll to Security -> Long-Lived Access Tokens.',
        '3. Click Create Token, name it Daqiao, and paste the token here.',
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
  }) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (widget.settingsMode) {
      final raw = controller.text.trim();
      final displayValue = raw.isEmpty
          ? (hint ?? 'Not set')
          : (obscureText ? '••••••••' : raw);
      final cleanLabel = label.replaceAll('*', '').trim();
      final radius = borderRadius ?? BorderRadius.circular(20);
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _openEditPreferenceDialog(
            controller: controller,
            title: cleanLabel,
            hint: hint,
            obscureText: obscureText,
          ),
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
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        displayValue,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: raw.isEmpty
                              ? scheme.onSurfaceVariant.withValues(alpha: 0.7)
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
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

    return TextField(
      controller: controller,
      obscureText: obscureText,
      style: TextStyle(color: scheme.onSurface, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        filled: true,
        fillColor: scheme.surfaceContainer,
        suffixIcon: helpKey != null
            ? IconButton(
                icon: const Icon(Icons.help_outline_rounded, size: 20),
                tooltip: 'How to get this key',
                onPressed: () => _showApiKeyHelpDialog(helpKey),
              )
            : null,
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
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
              content: TextField(
                controller: draft,
                autofocus: true,
                obscureText: obscured,
                style: const TextStyle(color: Colors.white, fontSize: 15),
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
