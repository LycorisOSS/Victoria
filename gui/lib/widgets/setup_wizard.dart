//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import '../services/daemon_config.dart';
import '../services/wifi_service.dart';
import 'wifi_picker.dart';
import '../theme.dart';
import 'link_share.dart';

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
  static const int _totalSteps = 6;

  // Settings mode: null shows the category menu, otherwise the open section.
  int? _settingsSection;

  static const List<({String title, String subtitle, IconData icon})>
      _settingsSections = [
    (
      title: 'Assistant',
      subtitle: 'Language, voice, and your name',
      icon: Icons.person_outline,
    ),
    (
      title: 'Wi-Fi',
      subtitle: 'Connect the appliance to a network',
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
      title: 'Services',
      subtitle: 'Spotify and smart home',
      icon: Icons.hub_outlined,
    ),
  ];

  static const List<({String code, String locale, String title, String subtitle})>
      _languageOptions = [
    (code: 'vi', locale: 'vi-VN', title: 'Tiếng Việt', subtitle: 'Giọng đọc tự nhiên'),
    (code: 'en', locale: 'en-US', title: 'English', subtitle: 'Natural US voice'),
    (code: 'ja', locale: 'ja-JP', title: '日本語', subtitle: '自然な音声'),
  ];

  late String _selectedLanguage;
  String _selectedEngine = 'gemini';
  String _selectedSmartHome = 'homeassistant';
  bool _enableSpotify = true;
  late final AssistantSettings _savedSettings;
  late final String _wakePhrase;

  bool _isTestingSpeaker = false;
  Timer? _speakerTestTimer;
  double _micLevel = 0.0;
  bool _audioIsVirtual = false;
  bool _audioUnavailable = false;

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
  final _ollamaHostController =
      TextEditingController(text: 'http://localhost:11434/v1');
  final _ollamaModelController = TextEditingController(text: 'qwen2.5:1.5b');
  final _openaiKeyController = TextEditingController();
  final _openaiModelController = TextEditingController(text: 'gpt-4o-mini');
  final _groqKeyController = TextEditingController();
  final _groqModelController =
      TextEditingController(text: 'llama-3.3-70b-versatile');
  final _haUrlController = TextEditingController(text: 'http://localhost:8123');
  final _haTokenController = TextEditingController();
  final _spotifyClientIdController = TextEditingController();
  final _spotifyClientSecretController = TextEditingController();
  final _spotifyRefreshTokenController = TextEditingController();
  final _oauthCallbackController = TextEditingController();

  Map<String, dynamic>? _oauthPromptData;
  String? _oauthSuccessMessage;
  bool _oauthSubmitting = false;
  bool _isSaving = false;
  Timer? _oauthSuccessTimer;
  Timer? _saveTimer;

  StreamSubscription<Map<String, dynamic>>? _oauthPromptSub;
  StreamSubscription<String>? _oauthSuccessSub;
  StreamSubscription<Map<String, dynamic>>? _configResponseSub;

  @override
  void initState() {
    super.initState();
    _savedSettings = loadAssistantSettings();
    _wakePhrase = loadDisplaySettings().wakePhrase;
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
    _nameController.text =
        runtimeName.isNotEmpty ? runtimeName : _savedSettings.userName;
    _googleClientIdController.text = _savedSettings.googleClientId;
    _openaiModelController.text = _savedSettings.openaiModel;
    _groqModelController.text = _savedSettings.groqModel;
    _ollamaHostController.text = _savedSettings.ollamaEndpoint;
    _ollamaModelController.text = _savedSettings.ollamaModel;
    _haUrlController.text = _savedSettings.haUrl;
    _spotifyClientIdController.text = _savedSettings.spotifyClientId;

    _audioLevelSub = widget.daemonService.audioLevels.listen((level) {
      if (!mounted) return;
      final target = _rmsToLevel(level.rms);
      setState(() {
        _micLevel = _micLevel * 0.55 + target * 0.45;
        _audioIsVirtual = level.virtualSource;
        _audioUnavailable = level.unavailable;
      });
    });
    widget.daemonService.connection.addListener(_handleConnectionChanged);

    _oauthPromptSub = widget.daemonService.oauthPrompts.listen((prompt) {
      if (mounted) {
        setState(() {
          _oauthPromptData = prompt;
        });
      }
    });

    _oauthSuccessSub = widget.daemonService.oauthSuccesses.listen((provider) {
      if (mounted) {
        final label = provider == 'spotify' ? 'Spotify' : 'Google';
        setState(() {
          _oauthPromptData = null;
          _oauthSubmitting = false;
          _oauthCallbackController.clear();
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

    _configResponseSub =
        widget.daemonService.configResponses.listen((response) {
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
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Settings saved.')),
          );
        }
        return;
      }

      final message = response['message'] as String? ?? 'Configuration failed.';
      _saveTimer?.cancel();
      setState(() {
        _isSaving = false;
        _oauthPromptData = null;
        _oauthSubmitting = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    });
  }

  @override
  void dispose() {
    widget.daemonService.connection.removeListener(_handleConnectionChanged);
    widget.daemonService.setAudioMonitor(false);
    _audioLevelSub?.cancel();
    _speakerTestTimer?.cancel();
    _oauthSuccessTimer?.cancel();
    _saveTimer?.cancel();
    _oauthPromptSub?.cancel();
    _oauthSuccessSub?.cancel();
    _configResponseSub?.cancel();

    _nameController.dispose();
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
    _spotifyClientIdController.dispose();
    _spotifyClientSecretController.dispose();
    _spotifyRefreshTokenController.dispose();
    _oauthCallbackController.dispose();
    _wifiPasswordController.dispose();

    super.dispose();
  }

  void _setStep(int step) {
    if (step == _currentStep) return;
    setState(() => _currentStep = step);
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
    widget.daemonService.updateConfig(
      userName: _nameController.text.trim().isNotEmpty
          ? _nameController.text.trim()
          : null,
      language: _selectedLanguage,
      llmProvider: _selectedEngine,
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
      spotifyClientId: _spotifyClientIdController.text.trim().isNotEmpty
          ? _spotifyClientIdController.text.trim()
          : null,
      spotifyClientSecret: _spotifyClientSecretController.text.trim().isNotEmpty
          ? _spotifyClientSecretController.text.trim()
          : null,
      spotifyRefreshToken: _spotifyRefreshTokenController.text.trim().isNotEmpty
          ? _spotifyRefreshTokenController.text.trim()
          : null,
    );
    widget.daemonService.setLanguage(_selectedLanguage);
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 12), () {
      if (!mounted || !_isSaving) return;
      setState(() => _isSaving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('No response from the brain; configuration was not saved.'),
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Daemon not connected')),
      );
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
    setState(() {
      _isScanningWifi = true;
      _wifiStatus = null;
      _wifiError = false;
    });
    final networks = await WifiService.scan();
    if (!mounted) return;
    setState(() {
      _isScanningWifi = false;
      _wifiNetworks = networks;
      if (networks.isEmpty) {
        _wifiStatus = 'No networks found';
      }
    });
  }

  void _selectWifi(WifiNetwork network) {
    setState(() {
      _selectedWifi = network;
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

  void _startGoogleOAuth() {
    if (!widget.daemonService.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Daemon not connected')),
      );
      return;
    }
    final clientId = _googleClientIdController.text.trim();
    if (clientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Enter the Google OAuth Client ID first.')),
      );
      return;
    }
    final secret = _googleClientSecretController.text.trim();
    widget.daemonService.updateConfig(
      googleClientId: clientId,
      googleClientSecret: secret.isNotEmpty ? secret : null,
    );
    widget.daemonService.startOAuth('google');
  }

  void _startSpotifyOAuth() {
    if (!widget.daemonService.isConnected) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Daemon not connected')),
      );
      return;
    }
    final clientId = _spotifyClientIdController.text.trim();
    if (clientId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter the Spotify Client ID first.')),
      );
      return;
    }
    final secret = _spotifyClientSecretController.text.trim();
    widget.daemonService.updateConfig(
      spotifyClientId: clientId,
      spotifyClientSecret: secret.isNotEmpty ? secret : null,
    );
    widget.daemonService.startOAuth('spotify');
  }

  void _finishSpotifyOAuth() {
    final callbackUrl = _oauthCallbackController.text.trim();
    if (callbackUrl.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Paste the URL from the browser address bar.'),
        ),
      );
      return;
    }
    setState(() => _oauthSubmitting = true);
    widget.daemonService.submitOAuthCallback('spotify', callbackUrl);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (widget.settingsMode) return _buildSettingsShell(theme, scheme);

    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      child: Stack(
        children: [
          Column(
            children: [
              _buildHeader(theme, scheme),
              const SizedBox(height: 14),
              Expanded(child: _buildCurrentStepContent()),
              const SizedBox(height: 12),
              _buildFooterNavigation(scheme),
            ],
          ),
          if (_oauthPromptData != null) _buildOAuthOverlay(theme, scheme),
          if (_oauthSuccessMessage != null) _buildSuccessBanner(theme, scheme),
        ],
      ),
    );
  }

  Widget _buildSettingsShell(ThemeData theme, ColorScheme scheme) {
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow.withValues(alpha: 0.97),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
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
                    child: const Text('Close'),
                  ),
                  FilledButton(
                    onPressed: _isSaving ? null : _saveSettings,
                    child: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Text('Save'),
                  ),
                ],
              ),
            ],
          ),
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
          width: 320,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(left: 4, bottom: 12),
                child: Text(
                  'Settings',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Expanded(
                child: _buildSettingsList(theme, scheme, open, compact: false),
              ),
            ],
          ),
        ),
        VerticalDivider(
          width: 25,
          thickness: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.4),
        ),
        Expanded(
          // A 1920 panel leaves ~1500 px here; unconstrained form fields
          // stretch into one wide line each and read badly.
          child: Align(
            alignment: Alignment.topLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 860),
              child: _buildSettingsSection(open),
            ),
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
                onPressed: () => setState(() => _settingsSection = null),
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
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: _settingsSections.length,
      itemBuilder: (context, index) {
        final section = _settingsSections[index];
        final active = !compact && index == selected;
        final tint =
            DaqiaoTheme.googleColors[index % DaqiaoTheme.googleColors.length];
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Material(
            color: active
                ? scheme.secondaryContainer
                : scheme.surfaceContainerHighest.withValues(alpha: 0.35),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => setState(() => _settingsSection = index),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: tint.withValues(alpha: 0.18),
                      ),
                      child: Icon(section.icon, size: 20, color: tint),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            section.title,
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: active
                                  ? scheme.onSecondaryContainer
                                  : null,
                            ),
                          ),
                          Text(
                            section.subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: active
                                  ? scheme.onSecondaryContainer
                                      .withValues(alpha: 0.75)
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
        return _buildWifiStep();
      case 2:
        return _buildAudioCalibrationStep();
      case 3:
        return _buildEngineStep();
      default:
        return _buildServicesStep();
    }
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
        return _buildWifiStep();
      case 2:
        return _buildAudioCalibrationStep();
      case 3:
        return _buildEngineStep();
      case 4:
        return _buildServicesStep();
      case 5:
        return _buildFinishStep();
      default:
        return const SizedBox.shrink();
    }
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
    final isVi = _selectedLanguage.startsWith('vi');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Choose Assistant Language',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Sets the speech recognition and voice model.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        for (final option in _languageOptions)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _LanguageRow(
              title: option.title,
              subtitle: option.subtitle,
              selected: _selectedLanguage.startsWith(option.code),
              onTap: () => setState(() => _selectedLanguage = option.locale),
            ),
          ),
        const SizedBox(height: 6),
        _buildInputField(
          controller: _nameController,
          label: isVi ? 'Tên của bạn *' : 'Your Name *',
          hint: isVi ? 'Nhập tên của bạn' : 'Enter your name',
        ),
      ],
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
        Row(
          children: [
            OutlinedButton.icon(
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
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _wifiStatus ?? 'Tap Scan to list nearby networks.',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: _wifiError ? scheme.error : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: scheme.surfaceContainerHighest.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: scheme.outlineVariant.withValues(alpha: 0.4)),
            ),
            child: _wifiNetworks.isEmpty
                ? Center(
                    child: Text(
                      _isScanningWifi
                          ? 'Scanning for networks...'
                          : 'No networks',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    itemCount: _wifiNetworks.length,
                    itemBuilder: (context, index) {
                      final network = _wifiNetworks[index];
                      final selected = _selectedWifi?.ssid == network.ssid;
                      return ListTile(
                        dense: true,
                        selected: selected,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        leading: Icon(
                          wifiSignalIcon(network.signal),
                          size: 18,
                          color: selected
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                        title: Text(
                          network.ssid,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13,
                          ),
                        ),
                        subtitle: Text(
                          network.isOpen ? 'Open' : 'Secured',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        trailing: selected
                            ? Icon(
                                Icons.check_circle,
                                size: 18,
                                color: scheme.primary,
                              )
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (!network.isOpen) ...[
                                    Icon(
                                      Icons.lock_outline,
                                      size: 14,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: 6),
                                  ],
                                  Text(
                                    '${network.signal}%',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                        onTap: () => _selectWifi(network),
                      );
                    },
                  ),
          ),
        ),
        if (_selectedWifi != null) ...[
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
        ],
      ],
    );
  }

  Widget _buildAudioCalibrationStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Audio Calibration',
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Check microphone input and test speaker playback.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              _buildSurfaceCard(
                scheme,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.mic_none_rounded,
                          size: 18,
                          color: DaqiaoTheme.googleGreen,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Microphone Level',
                          style: theme.textTheme.labelLarge,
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
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _micLevel,
                        minHeight: 8,
                        backgroundColor: scheme.surfaceContainerHighest,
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
                        if (_audioUnavailable) {
                          return Text(
                            'No microphone detected; audio input is unavailable.',
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.error,
                            ),
                          );
                        }
                        if (_audioIsVirtual) {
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
                ),
              ),
              Material(
                color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(20),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _testSpeaker,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.volume_up_outlined,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          _isTestingSpeaker
                              ? 'Speaking...'
                              : 'Test Speaker',
                          style: theme.textTheme.labelLarge,
                        ),
                        const Spacer(),
                        if (_isTestingSpeaker)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        else
                          Icon(
                            Icons.play_arrow_rounded,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEngineStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'AI Assistant Engine',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Select the speech and reasoning provider.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _engineChip(
                'gemini',
                'Google Gemini',
                Icons.auto_awesome,
              ),
              _engineChip('local', 'Ollama', Icons.memory),
              _engineChip('openai', 'OpenAI', Icons.hub_outlined),
              _engineChip('groq', 'Groq', Icons.bolt_outlined),
            ],
          ),
          const SizedBox(height: 14),
          if (_selectedEngine == 'gemini') ...[
            _buildInputField(
              controller: _geminiKeyController,
              label: 'Gemini API Key',
              hint: _savedSettings.hasGeminiApiKey
                  ? 'Configured; leave blank to keep'
                  : 'From Google AI Studio',
              obscureText: true,
            ),
            const SizedBox(height: 10),
            Text(
              'Or sign in with a Google OAuth client:',
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _googleClientIdController,
              label: 'Google OAuth Client ID',
              hint: 'TV and Limited Input client',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _googleClientSecretController,
              label: 'Google OAuth Client Secret',
              hint: _savedSettings.hasGoogleClientSecret
                  ? 'Configured; leave blank to keep'
                  : null,
              obscureText: true,
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _startGoogleOAuth,
              icon: const Icon(Icons.login, size: 18),
              label: const Text('Sign in with Google'),
            ),
          ] else if (_selectedEngine == 'local') ...[
            _buildInputField(
              controller: _ollamaHostController,
              label: 'Ollama Endpoint',
              hint: 'http://localhost:11434/v1',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _ollamaModelController,
              label: 'Ollama Model',
              hint: 'qwen2.5:1.5b',
            ),
          ] else if (_selectedEngine == 'openai') ...[
            _buildInputField(
              controller: _openaiKeyController,
              label: 'OpenAI API Key',
              hint: _savedSettings.hasOpenAiApiKey
                  ? 'Configured; leave blank to keep'
                  : 'sk-...',
              obscureText: true,
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _openaiModelController,
              label: 'Model',
              hint: 'gpt-4o-mini',
            ),
          ] else if (_selectedEngine == 'groq') ...[
            _buildInputField(
              controller: _groqKeyController,
              label: 'Groq API Key',
              hint: _savedSettings.hasGroqApiKey
                  ? 'Configured; leave blank to keep'
                  : 'gsk_...',
              obscureText: true,
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _groqModelController,
              label: 'Model',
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

  Widget _engineChip(String value, String label, IconData icon) {
    final selected = _selectedEngine == value;
    return ChoiceChip(
      avatar: Icon(icon, size: 16),
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      onSelected: (_) => setState(() => _selectedEngine = value),
    );
  }

  Widget _buildServicesStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Media',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Connect smart home and music providers.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            initialValue: _selectedSmartHome,
            decoration: const InputDecoration(
              labelText: 'Smart Home Provider',
              prefixIcon: Icon(Icons.home_outlined, size: 18),
            ),
            items: const [
              DropdownMenuItem(
                value: 'homeassistant',
                child: Text('Home Assistant'),
              ),
              DropdownMenuItem(
                value: 'mqtt',
                enabled: false,
                child: Text('MQTT (not implemented)'),
              ),
            ],
            onChanged: (value) {
              if (value != null) {
                setState(() => _selectedSmartHome = value);
              }
            },
          ),
          if (_selectedSmartHome == 'homeassistant') ...[
            const SizedBox(height: 8),
            _buildInputField(
              controller: _haUrlController,
              label: 'Home Assistant URL',
              hint: 'http://localhost:8123',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _haTokenController,
              label: 'Access Token',
              hint: _savedSettings.hasHaToken
                  ? 'Configured; leave blank to keep'
                  : null,
              obscureText: true,
            ),
          ],
          const SizedBox(height: 12),
          Material(
            color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: SwitchListTile(
              value: _enableSpotify,
              onChanged: (value) => setState(() => _enableSpotify = value),
              secondary: Icon(
                Icons.music_note_outlined,
                size: 20,
                color: DaqiaoTheme.googleGreen,
              ),
              title: const Text('Spotify'),
              subtitle: const Text('Playback control'),
            ),
          ),
          if (_enableSpotify) ...[
            const SizedBox(height: 8),
            _buildInputField(
              controller: _spotifyClientIdController,
              label: 'Spotify Client ID',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _spotifyClientSecretController,
              label: 'Spotify Client Secret',
              hint: _savedSettings.hasSpotifyClientSecret
                  ? 'Configured; leave blank to keep'
                  : 'Optional for PKCE sign-in',
              obscureText: true,
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _startSpotifyOAuth,
              icon: const Icon(Icons.login, size: 18),
              label: const Text('Sign in with Spotify'),
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _spotifyRefreshTokenController,
              label: 'Refresh Token',
              hint: _savedSettings.hasSpotifyRefreshToken
                  ? 'Configured; leave blank to keep'
                  : 'Filled automatically after sign-in',
              obscureText: true,
            ),
          ],
          const SizedBox(height: 16),
          Text(
            'Documents',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Insert a USB drive with PDF, DOCX, or text files, then import.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: widget.daemonService.importDocuments,
              icon: const Icon(Icons.usb, size: 18),
              label: const Text('Import from USB'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSurfaceCard(ColorScheme scheme, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.4)),
      ),
      child: child,
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool obscureText = false,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return TextField(
      controller: controller,
      obscureText: obscureText,
      style: TextStyle(color: scheme.onSurface, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
      ),
    );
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
        Row(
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

  Widget _buildOAuthOverlay(ThemeData theme, ColorScheme scheme) {
    final provider = _oauthPromptData!['provider'] as String? ?? 'google';
    if (provider == 'spotify') {
      return _buildSpotifyOAuthOverlay(theme, scheme);
    }
    return _buildGoogleOAuthOverlay(theme, scheme);
  }

  Widget _buildOAuthSurface(ColorScheme scheme, List<Widget> children) {
    return Positioned.fill(
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.6)),
        ),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: children,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGoogleOAuthOverlay(ThemeData theme, ColorScheme scheme) {
    final verificationUrl = _oauthPromptData!['verification_url'] as String? ??
        'https://www.google.com/device';
    final userCode = _oauthPromptData!['user_code'] as String? ?? '----';

    return _buildOAuthSurface(scheme, [
      Icon(Icons.qr_code_2, size: 44, color: scheme.primary),
      const SizedBox(height: 8),
      Text(
        'Sign in with Google',
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Visit $verificationUrl and enter this code:',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.3,
        ),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          userCode,
          style: TextStyle(
            color: scheme.onPrimaryContainer,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: 3,
          ),
        ),
      ),
      const SizedBox(height: 12),
      LinkSharePanel(
        url: verificationUrl,
        title: 'Google',
        hint: 'Scan with your phone, then enter the code above',
        size: 112,
      ),
      const SizedBox(height: 12),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(
            'Waiting for authorization...',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      TextButton(
        onPressed: () => setState(() => _oauthPromptData = null),
        child: const Text('Cancel'),
      ),
    ]);
  }

  Widget _buildSpotifyOAuthOverlay(ThemeData theme, ColorScheme scheme) {
    final authUrl = _oauthPromptData!['verification_url'] as String? ?? '';
    final redirectUri = _oauthPromptData!['redirect_uri'] as String? ?? '';

    return _buildOAuthSurface(scheme, [
      Icon(Icons.music_note_rounded, size: 40, color: DaqiaoTheme.googleGreen),
      const SizedBox(height: 8),
      Text(
        'Sign in with Spotify',
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Register the redirect URI below in your Spotify app, then open the '
        'authorization link on another device.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.3,
        ),
      ),
      const SizedBox(height: 10),
      Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(12),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 88),
          child: SingleChildScrollView(
            child: SelectableText(
              authUrl,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      LinkSharePanel(
        url: authUrl,
        title: 'Spotify',
        hint: 'Scan with the phone holding your Spotify account',
        size: 104,
      ),
      const SizedBox(height: 10),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Redirect URI: ',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          Expanded(
            child: SelectableText(
              redirectUri,
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurface,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _oauthCallbackController,
        style: TextStyle(color: scheme.onSurface, fontSize: 12),
        decoration: const InputDecoration(
          labelText: 'Callback URL',
          hintText: 'http://127.0.0.1:8888/callback?code=...',
          isDense: true,
        ),
      ),
      const SizedBox(height: 10),
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          TextButton(
            onPressed: () {
              setState(() {
                _oauthPromptData = null;
                _oauthSubmitting = false;
              });
            },
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: _oauthSubmitting ? null : _finishSpotifyOAuth,
            child: _oauthSubmitting
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('Finish'),
          ),
        ],
      ),
    ]);
  }

  Widget _buildSuccessBanner(ThemeData theme, ColorScheme scheme) {
    return Positioned(
      top: 8,
      left: 8,
      right: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.check_circle,
              size: 16,
              color: scheme.onPrimaryContainer,
            ),
            const SizedBox(width: 8),
            Text(
              _oauthSuccessMessage!,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;

  const _LanguageRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: selected
            ? scheme.primary.withValues(alpha: 0.14)
            : scheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: selected
              ? scheme.primary.withValues(alpha: 0.7)
              : scheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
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
                if (selected)
                  Icon(Icons.check_circle, size: 20, color: scheme.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
