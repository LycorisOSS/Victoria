//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/assistant_state.dart';
import '../models/weather_data.dart';
import '../services/app_strings.dart';
import '../services/backdrop_service.dart';
import '../services/daemon_client.dart';
import '../services/daemon_config.dart';
import '../services/weather_service.dart';
import '../services/wifi_service.dart';
import '../theme.dart';
import 'album_wallpaper_view.dart';
import 'backdrop_ambient_view.dart';
import 'document_viewer.dart';
import 'froggy_ambient_view.dart';
import 'glowing_border.dart';
import 'setup_wizard.dart';
import 'smarthome_grid.dart';
import 'spotify_car_thing.dart';
import 'wifi_picker.dart';

part 'assistant_components.dart';

class AssistantScreen extends StatefulWidget {
  final DaemonService daemonService;
  final DisplaySettings displaySettings;
  final bool skipFirstRunSetup;

  const AssistantScreen({
    super.key,
    required this.daemonService,
    this.displaySettings = const DisplaySettings(),
    this.skipFirstRunSetup = false,
  });

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  AssistantState _state = AssistantState.idle;
  String? _query;
  String? _response;
  bool _showDebugPanel = false;
  bool _showSetupWizard = false;
  bool _showSettings = false;
  bool _setupRequired = false;
  BackdropMode _backdropMode = BackdropMode.froggy;
  bool _spotifyAlbumWallpaper = false;
  bool _kodiEnabled = false;
  bool _wifiOnline = true;
  Timer? _wifiStatusTimer;
  bool _launchingKodi = false;
  Timer? _kodiLaunchTimer;
  MediaState _media = const MediaState();
  bool get _enableFroggy => _backdropMode != BackdropMode.minimalDark;
  bool _dimmed = false;
  bool _blanked = false;
  bool _spotifyOpen = false;
  // Simulation and debug hotkeys stay off on a shipped appliance; pass
  // DAQIAO_DEBUG_KEYS=1 to flutter-pi to get the development bindings back.
  final bool _debugKeys = Platform.environment['DAQIAO_DEBUG_KEYS'] == '1';

  Timer? _dimTimer;
  Timer? _blankTimer;
  Timer? _weatherPollTimer;
  late final WeatherService _weatherService;
  WeatherData? _outdoorWeather;

  late final FocusNode _shortcutFocus;
  late PageController _pageController;
  int _currentPage = 0;
  StreamSubscription<AssistantEvent>? _eventsSubscription;
  StreamSubscription<String>? _languageSubscription;
  StreamSubscription<UsbStorageState>? _usbSubscription;
  StreamSubscription<MediaState>? _mediaSubscription;
  UsbStorageState? _usbBanner;
  Timer? _usbBannerTimer;

  void _checkFirstBoot() {
    final complete = widget.skipFirstRunSetup || SetupState.isComplete();
    _setupRequired = !complete;
    _showSetupWizard = !complete;
  }

  @override
  void initState() {
    super.initState();
    _checkFirstBoot();
    _backdropMode = loadBackdropMode();
    _spotifyAlbumWallpaper = loadSpotifyAlbumWallpaper();
    _kodiEnabled = loadAssistantSettings().kodiEnabled;
    _weatherService = WeatherService.fromConfig();
    _media = widget.daemonService.currentMedia;
    _loadOutdoorWeather();
    _weatherPollTimer = Timer.periodic(
      const Duration(minutes: 30),
      (_) => _loadOutdoorWeather(),
    );
    _pageController = PageController(initialPage: 0);
    _shortcutFocus = FocusNode(debugLabel: 'AssistantShortcuts');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _shortcutFocus.requestFocus();
      }
    });

    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    _scheduleIdleTimers();

    _eventsSubscription = widget.daemonService.events.listen((event) {
      if (!mounted) return;
      _registerActivity(
        wake: widget.displaySettings.wakeOnVoice &&
            event.state != AssistantState.idle,
      );
      setState(() {
        _state = event.state;
        _query = event.query;
        _response = event.response;
        if (event.state == AssistantState.listening ||
            event.state == AssistantState.speaking) {
          _showSetupWizard = false;
        }
      });

    });

    _languageSubscription = widget.daemonService.languageEvents.listen((_) {
      if (mounted) setState(() {});
    });
    _usbSubscription = widget.daemonService.usbStorageEvents.listen((usb) {
      if (!mounted) return;
      _usbBannerTimer?.cancel();
    _wifiStatusTimer?.cancel();
      if (usb.mounted) {
        _registerActivity(wake: true);
        setState(() => _usbBanner = usb);
        _usbBannerTimer = Timer(const Duration(seconds: 10), () {
          if (mounted) setState(() => _usbBanner = null);
        });
      } else {
        setState(() => _usbBanner = null);
      }
    });
    _mediaSubscription = widget.daemonService.mediaEvents.listen((media) {
      if (mounted) setState(() => _media = media);
    });
    if (!widget.daemonService.simulate &&
        !Platform.environment.containsKey('FLUTTER_TEST') &&
        WifiService.isSupported) {
      _refreshWifiStatus();
      _wifiStatusTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => _refreshWifiStatus(),
      );
    }
  }

  Future<void> _refreshWifiStatus() async {
    final status = await WifiService.checkStatus();
    if (mounted && status.isOnline != _wifiOnline) {
      setState(() => _wifiOnline = status.isOnline);
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _dimTimer?.cancel();
    _blankTimer?.cancel();
    _weatherPollTimer?.cancel();
    _weatherService.dispose();
    _shortcutFocus.dispose();
    _pageController.dispose();
    _eventsSubscription?.cancel();
    _languageSubscription?.cancel();
    _usbSubscription?.cancel();
    _mediaSubscription?.cancel();
    _usbBannerTimer?.cancel();
    _wifiStatusTimer?.cancel();
    _kodiLaunchTimer?.cancel();
    super.dispose();
  }

  bool _handleGlobalKey(KeyEvent event) {
    if (event is KeyDownEvent) {
      _registerActivity(wake: true);
    }
    return false;
  }

  void _registerActivity({bool wake = false}) {
    if (wake && (_dimmed || _blanked)) {
      setState(() {
        _dimmed = false;
        _blanked = false;
      });
    }
    _scheduleIdleTimers();
  }

  void _scheduleIdleTimers() {
    _dimTimer?.cancel();
    _blankTimer?.cancel();

    final display = widget.displaySettings;
    if (display.dimAfterSeconds > 0) {
      _dimTimer = Timer(Duration(seconds: display.dimAfterSeconds), () {
        if (!mounted || _blanked) return;
        setState(() => _dimmed = true);
      });
    }
    if (display.blankAfterSeconds > 0) {
      _blankTimer = Timer(Duration(seconds: display.blankAfterSeconds), () {
        if (!mounted) return;
        setState(() {
          _blanked = true;
          _dimmed = false;
        });
      });
    }
  }

  Future<void> _loadOutdoorWeather() async {
    final w = await _weatherService.fetchWeather();
    if (!mounted || w == null) return;
    setState(() => _outdoorWeather = w);
  }

  void _goToPage(int page) {
    debugPrint('[INFO] _goToPage($page) hasClients=${_pageController.hasClients}');
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _toggleFroggy() {
    setState(() {
      switch (_backdropMode) {
        case BackdropMode.froggy:
          _backdropMode = BackdropMode.googleBackdrop;
          break;
        case BackdropMode.googleBackdrop:
          _backdropMode = BackdropMode.minimalDark;
          break;
        case BackdropMode.minimalDark:
          _backdropMode = BackdropMode.froggy;
          break;
      }
    });
    saveBackdropMode(_backdropMode);
    if (_enableFroggy) _goToPage(0);
  }

  Future<void> _openTimerSheet() {
    return showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _TimerSheet(daemonService: widget.daemonService),
    );
  }

  Future<void> _openSpotifyActivity({bool startInPlayer = false}) async {
    debugPrint('[INFO] _openSpotifyActivity(startInPlayer=$startInPlayer)');
    if (mounted) setState(() => _spotifyOpen = true);
    try {
      await Navigator.of(context).push(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 180),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (context, animation, secondaryAnimation) =>
              _MetroAppLaunchWrapper(
            backgroundColor: Colors.black,
            logo: CustomPaint(painter: _SpotifyLogoPainter()),
            child: SpotifyCarThingActivity(
              daemonService: widget.daemonService,
              startInPlayer: startInPlayer || widget.daemonService.simulate,
              onConfigure: () {
                Navigator.of(context).pop();
                if (mounted) {
                  _openSettingsActivity();
                }
              },
            ),
          ),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: Curves.easeOut,
              ),
              child: child,
            );
          },
        ),
      );
    } finally {
      if (mounted) setState(() => _spotifyOpen = false);
    }
  }

  Future<void> _openSettingsActivity() async {
    if (!mounted || _showSettings) return;
    setState(() => _showSettings = true);
    final scheme = Theme.of(context).colorScheme;
    const bg = Colors.black;
    try {
      await Navigator.of(context).push(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 180),
          reverseTransitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (routeCtx, animation, secondaryAnimation) =>
              _MetroAppLaunchWrapper(
            backgroundColor: bg,
            logo: CustomPaint(
              painter: _SettingsGearPainter(color: scheme.onSurface),
            ),
            child: Scaffold(
              backgroundColor: bg,
              body: SafeArea(
                child: SetupWizardWidget(
                  daemonService: widget.daemonService,
                  settingsMode: true,
                  onFinish: () {
                    Navigator.of(routeCtx).pop();
                  },
                ),
              ),
            ),
          ),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: Curves.easeOut,
              ),
              child: child,
            );
          },
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _showSettings = false;
          _backdropMode = loadBackdropMode();
    _spotifyAlbumWallpaper = loadSpotifyAlbumWallpaper();
    _kodiEnabled = loadAssistantSettings().kodiEnabled;
        });
      }
    }
  }

  void _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    // A focused text field owns the keyboard; otherwise typing "2" in a Wi-Fi
    // password would drive the assistant.
    if (!_shortcutFocus.hasPrimaryFocus) return;
    if (!_debugKeys) return;

    if (event.logicalKey == LogicalKeyboardKey.digit1) {
      _simulate(AssistantState.idle);
    } else if (event.logicalKey == LogicalKeyboardKey.digit2) {
      _simulate(AssistantState.listening);
    } else if (event.logicalKey == LogicalKeyboardKey.digit3) {
      _simulate(AssistantState.thinking, query: 'What time is it?');
    } else if (event.logicalKey == LogicalKeyboardKey.digit4) {
      _simulate(
        AssistantState.speaking,
        query: 'What time is it?',
        response: 'The current time is 02:45 PM.',
      );
    } else if (event.logicalKey == LogicalKeyboardKey.digit5) {
      _goToPage(0);
    } else if (event.logicalKey == LogicalKeyboardKey.digit6) {
      _goToPage(1);
    } else if (event.logicalKey == LogicalKeyboardKey.digit7) {
      _openSpotifyActivity(startInPlayer: true);
    } else if (event.logicalKey == LogicalKeyboardKey.digit8 ||
        event.logicalKey == LogicalKeyboardKey.keyW) {
      if (!_showSettings) {
        _openSettingsActivity();
      } else {
        Navigator.of(context).maybePop();
      }
    } else if (event.logicalKey == LogicalKeyboardKey.keyF) {
      _toggleFroggy();
    } else if (event.logicalKey == LogicalKeyboardKey.keyM) {
      widget.daemonService.togglePlayback();
    } else if (event.logicalKey == LogicalKeyboardKey.keyD) {
      setState(() => _showDebugPanel = !_showDebugPanel);
    }
  }

  void _simulate(AssistantState state, {String? query, String? response}) {
    widget.daemonService.simulateState(state, query: query, response: response);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final theme = Theme.of(context);

    if (_setupRequired) {
      return Scaffold(
        backgroundColor: theme.colorScheme.surfaceContainerLowest,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: SetupWizardWidget(
              daemonService: widget.daemonService,
              onFinish: _finishSetup,
            ),
          ),
        ),
      );
    }

    return KeyboardListener(
      focusNode: _shortcutFocus,
      onKeyEvent: _handleShortcut,
      child: Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (_) => _registerActivity(wake: true),
        child: Scaffold(
          backgroundColor: theme.colorScheme.surfaceContainerLowest,
          body: Stack(
            children: [
              Positioned.fill(
                child: Visibility(
                  visible: !_blanked,
                  maintainState: true,
                  // Stop every ticker (border glow, waveform, Flare actor)
                  // while the screen is dimmed or blanked.
                  child: TickerMode(
                    enabled: !_blanked && !_dimmed && !_spotifyOpen,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: GlowingAssistantBorder(
                            state: _state,
                            cornerRadius: 0,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                    Offstage(
                                      offstage:
                                          _showSetupWizard || _showSettings,
                                      child: TickerMode(
                                        enabled:
                                            !_showSetupWizard && !_showSettings,
                                        child: PageView(
                                          controller: _pageController,
                                          onPageChanged: (page) => setState(
                                            () => _currentPage = page,
                                          ),
                                          children: [
                                            _KeepAlivePage(
                                              child: TickerMode(
                                                enabled: _currentPage == 0,
                                                child: _buildAssistantPage(),
                                              ),
                                            ),
                                            _KeepAlivePage(
                                              child: TickerMode(
                                                enabled: _currentPage == 1,
                                                child: DecoratedBox(
                                                  decoration: BoxDecoration(
                                                    gradient: LinearGradient(
                                                      begin: Alignment.topLeft,
                                                      end:
                                                          Alignment.bottomRight,
                                                      colors: [
                                                        scheme
                                                            .surfaceContainerLow,
                                                        scheme
                                                            .surfaceContainerLowest,
                                                      ],
                                                    ),
                                                  ),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsets
                                                            .fromLTRB(
                                                      0,
                                                      52,
                                                      0,
                                                      12,
                                                    ),
                                                    child: SmartHomeGridWidget(
                                                      daemonService:
                                                          widget.daemonService,
                                                      onOpenSpotify: () =>
                                                          _openSpotifyActivity(),
                                                      onOpenKodi: _kodiEnabled
                                                          ? _launchKodi
                                                          : null,
                                                      onOpenTimers:
                                                          _openTimerSheet,
                                                      onOpenDocuments: () =>
                                                          showModalBottomSheet<
                                                              void>(
                                                        context: context,
                                                        isScrollControlled:
                                                            true,
                                                        backgroundColor:
                                                            Colors.transparent,
                                                        builder: (_) =>
                                                            DocumentViewerSheet(
                                                          daemonService: widget
                                                              .daemonService,
                                                        ),
                                                      ),
                                                      onOpenSettings:
                                                          _openSettingsActivity,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (_showSetupWizard) _buildSetupWizard(),
                                  ],
                                ),
                              ),
                            ),
                        // Top bar only on Smart Home page (ambient page is edge-to-edge Nest Hub style).
                        if (!_showSettings &&
                            !_showSetupWizard &&
                            _currentPage == 1)
                          _buildTopBar(scheme),
                        if (_showDebugPanel && _debugKeys)
                          Positioned(
                            bottom: 24,
                            left: 24,
                            right: 24,
                            child: _buildDebugPanel(scheme),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
              if (_dimmed)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _registerActivity(wake: true),
                    child: ColoredBox(
                      color: Colors.black.withValues(alpha: 0.55),
                    ),
                  ),
                ),
              if (_usbBanner != null) _buildUsbBanner(scheme, theme),
              if (_blanked)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _registerActivity(wake: true),
                    child: const ColoredBox(color: Colors.black),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _launchKodi() async {
    if (_launchingKodi) return;
    _launchingKodi = true;
    _kodiLaunchTimer?.cancel();
    _kodiLaunchTimer = Timer(const Duration(milliseconds: 1350), () {
      if (mounted) {
        widget.daemonService.sendKodiCommand('launch');
      }
    });
    final navigator = Navigator.of(context);
    Future.delayed(const Duration(seconds: 5), () {
      if (mounted && _launchingKodi && navigator.canPop()) {
        navigator.pop();
      }
    });
    try {
      await navigator.push<void>(
        PageRouteBuilder<void>(
          transitionDuration: const Duration(milliseconds: 220),
          pageBuilder: (_, __, ___) => const _MetroAppLaunchWrapper(
            backgroundColor: Colors.black,
            logo: Icon(Icons.tv_rounded, size: 72, color: Colors.white),
            child: ColoredBox(color: Colors.black),
          ),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            return FadeTransition(
              opacity: CurvedAnimation(
                parent: animation,
                curve: Curves.easeOut,
              ),
              child: child,
            );
          },
        ),
      );
    } finally {
      _kodiLaunchTimer?.cancel();
      _launchingKodi = false;
    }
  }

  void _openDocumentViewer() {
    setState(() => _usbBanner = null);
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => DocumentViewerSheet(daemonService: widget.daemonService),
    );
  }

  String _s(String key, String fallback, [Map<String, String>? args]) {
    var text = AppStrings.get(
      widget.daemonService.language,
      key,
      fallback: fallback,
    );
    if (args != null) {
      for (final entry in args.entries) {
        text = text.replaceAll('{${entry.key}}', entry.value);
      }
    }
    return text;
  }

  Widget _buildUsbBanner(ColorScheme scheme, ThemeData theme) {
    final usb = _usbBanner!;
    final parts = <String>[];
    if (usb.docCount > 0) {
      parts.add(
        _s('usb_docs_count', '{count} docs', {'count': '${usb.docCount}'}),
      );
    }
    if (usb.audioCount > 0) {
      parts.add(
        _s('usb_audio_count', '{count} audio', {'count': '${usb.audioCount}'}),
      );
    }
    final detail = parts.isEmpty
        ? _s('usb_ready', 'USB drive ready')
        : parts.join(' • ');

    return Positioned(
      top: 18,
      left: 20,
      right: 20,
      child: Material(
        color: const Color(0xFF1A1C20),
        elevation: 6,
        borderRadius: BorderRadius.circular(18),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.usb_rounded, size: 20, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _s('usb_connected_title', 'USB connected'),
                      style: theme.textTheme.labelLarge?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      detail,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: _openDocumentViewer,
                child: Text(_s('usb_view_docs', 'View')),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                color: scheme.onSurfaceVariant,
                onPressed: () => setState(() => _usbBanner = null),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(ColorScheme scheme) {
    final showLabels = MediaQuery.sizeOf(context).width >= 620;
    final rightActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _topIconButton(
          icon: Icons.settings_outlined,
          tooltip: 'Settings (8)',
          color: _showSettings ? scheme.primary : null,
          onPressed: _openSettingsActivity,
        ),
      ],
    );

    return Positioned(
      top: 20,
      left: 28,
      right: 28,
      child: RepaintBoundary(
        child: SizedBox(
          height: 40,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: _wifiStatusButton(),
              ),
              if (!_showSetupWizard && !_showSettings)
                SegmentedButton<int>(
                  segments: [
                    ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.mic_none_rounded, size: 18),
                      label: showLabels
                          ? Text(
                              AppStrings.get(
                                widget.daemonService.language,
                                'nav_assistant',
                                fallback: 'Assistant',
                              ),
                            )
                          : null,
                    ),
                    ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.home_outlined, size: 18),
                      label: showLabels
                          ? Text(
                              AppStrings.get(
                                widget.daemonService.language,
                                'nav_home',
                                fallback: 'Home',
                              ),
                            )
                          : null,
                    ),
                  ],
                  selected: {_currentPage},
                  onSelectionChanged: (selected) => _goToPage(selected.first),
                  showSelectedIcon: false,
                  style: const ButtonStyle(
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              Align(
                alignment: Alignment.centerRight,
                child: rightActions,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wifiStatusButton() {
    final scheme = Theme.of(context).colorScheme;
    final online = _wifiOnline;
    return _topIconButton(
      icon: online ? Icons.wifi : Icons.wifi_off_rounded,
      tooltip: online ? 'Wi-Fi connected' : 'Wi-Fi disconnected',
      color: online ? DaqiaoTheme.googleGreen : scheme.error,
      borderColor: online ? DaqiaoTheme.googleGreen : scheme.error,
      onPressed: () async {
        await WifiPickerSheet.show(context);
        if (!widget.daemonService.simulate &&
            !Platform.environment.containsKey('FLUTTER_TEST') &&
            WifiService.isSupported) {
          await _refreshWifiStatus();
        }
      },
    );
  }

  Widget _topIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color? color,
    Color? borderColor,
  }) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: 20,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHigh,
        foregroundColor: color ?? scheme.onSurfaceVariant,
        minimumSize: const Size(40, 40),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: CircleBorder(
          side: borderColor != null
              ? BorderSide(color: borderColor, width: 1.5)
              : BorderSide.none,
        ),
      ),
      icon: Icon(icon),
    );
  }

  void _finishSetup() {
    if (!mounted) return;
    SetupState.markComplete();
    setState(() {
      _setupRequired = false;
      _showSetupWizard = false;
      _backdropMode = loadBackdropMode();
    _spotifyAlbumWallpaper = loadSpotifyAlbumWallpaper();
    _kodiEnabled = loadAssistantSettings().kodiEnabled;
    });
  }

  Widget _buildSetupWizard() {
    return ColoredBox(
      color: Theme.of(context).colorScheme.surfaceContainerLowest,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 48, 20, 20),
          child: SetupWizardWidget(
            daemonService: widget.daemonService,
            onFinish: _finishSetup,
            onCancel: () {
              setState(() => _showSetupWizard = false);
            },
          ),
        ),
      ),
    );
  }

  Widget _buildAssistantPage() {
    final content = _state == AssistantState.idle
        ? _buildAmbientIdleScreen()
        : Center(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: _buildCenterContent(),
            ),
          );

    final artUrl = _media.albumArtUrl ?? '';
    if (_spotifyAlbumWallpaper && _media.isPlaying && artUrl.isNotEmpty) {
      return AlbumWallpaperView(
        imageUrl: artUrl,
        overlayContent: content,
      );
    }

    switch (_backdropMode) {
      case BackdropMode.minimalDark:
        final scheme = Theme.of(context).colorScheme;
        return DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [scheme.surfaceContainerLow, scheme.surfaceContainerLowest],
            ),
          ),
          child: content,
        );
      case BackdropMode.googleBackdrop:
        return BackdropAmbientView(overlayContent: content);
      case BackdropMode.froggy:
        return FroggyAmbientView(overlayContent: content);
    }
  }

  Widget _buildCenterContent() {
    switch (_state) {
      case AssistantState.idle:
        return _buildAmbientIdleScreen();
      case AssistantState.listening:
        return _buildListeningScreen();
      case AssistantState.thinking:
        return _buildThinkingScreen();
      case AssistantState.speaking:
        return _buildSpeakingScreen();
    }
  }

  Widget _buildAmbientIdleScreen() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 28),
      child: Column(
        children: [
          const Spacer(),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    RepaintBoundary(
                      child: _AmbientClock(
                        language: widget.daemonService.language,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (_outdoorWeather != null)
                          _GlassPill(
                            icon: Icons.wb_sunny_outlined,
                            iconColor: DaqiaoTheme.googleYellow,
                            child: Text(
                              _weatherService.cityName != null
                                  ? '${_outdoorWeather!.temperatureC.round()}${_weatherService.temperatureUnit} · ${_weatherService.cityName}'
                                  : '${_outdoorWeather!.temperatureC.round()}${_weatherService.temperatureUnit} · ${_outdoorWeather!.description}',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.85),
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        _buildTemperaturePill(),
                        _TimerPill(
                          daemonService: widget.daemonService,
                          onTap: _openTimerSheet,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SpotifyHomeWidget(
                    daemonService: widget.daemonService,
                    onTap: () => _openSpotifyActivity(),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    children: [
                      if (_kodiEnabled)
                        _topIconButton(
                          icon: Icons.tv_rounded,
                          tooltip: _s('kodi_title', 'Kodi'),
                          onPressed: _launchKodi,
                        ),
                      _topIconButton(
                        icon: Icons.home_outlined,
                        tooltip: AppStrings.get(
                          widget.daemonService.language,
                          'home_controls',
                          fallback: 'Home controls',
                        ),
                        onPressed: () => _goToPage(1),
                      ),
                      _topIconButton(
                        icon: Icons.add_alarm,
                        tooltip: 'Timers',
                        onPressed: _openTimerSheet,
                      ),
                      _wifiStatusButton(),
                      _topIconButton(
                        icon: Icons.settings_outlined,
                        tooltip: 'Settings (8)',
                        onPressed: _openSettingsActivity,
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTemperaturePill() {
    return StreamBuilder<List<SmartHomeDeviceState>>(
      stream: widget.daemonService.deviceEvents,
      initialData: widget.daemonService.devices,
      builder: (context, snapshot) {
        final devices = snapshot.data ?? widget.daemonService.devices;
        SmartHomeDeviceState? sensor;
        SmartHomeDeviceState? fallbackSensor;
        for (final device in devices) {
          if (device.deviceType != 'sensor') continue;
          fallbackSensor ??= device;
          final deviceClass = device.attributes['device_class'];
          final unit = device.attributes['unit_of_measurement'] ??
              device.attributes['unit'];
          if (deviceClass == 'temperature' || unit == '°C') {
            sensor = device;
            break;
          }
        }
        sensor ??= fallbackSensor;
        if (sensor == null) return const SizedBox.shrink();
        final unit = (sensor.attributes['unit_of_measurement'] ??
                sensor.attributes['unit'] ??
                '°C')
            .toString();
        return _GlassPill(
          icon: Icons.thermostat_rounded,
          iconColor: DaqiaoTheme.googleGreen,
          child: Text(
            '${sensor.state}$unit · ${sensor.room}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.85),
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
      },
    );
  }

  Widget _buildListeningScreen() {
    final isVi = widget.daemonService.language == 'vi-VN';
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const _ListeningWaveform(),
        const SizedBox(height: 20),
        _GlassPill(
          child: Text(
            isVi ? 'Đang lắng nghe...' : 'Listening...',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildThinkingScreen() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_query != null) ...[
          _GlassPill(
            child: Text(
              '"$_query"',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.9),
                fontSize: 15,
                fontStyle: FontStyle.italic,
              ),
            ),
          ),
          const SizedBox(height: 18),
        ],
        const SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(
            strokeWidth: 3,
            color: DaqiaoTheme.googleBlue,
          ),
        ),
      ],
    );
  }

  Widget _buildSpeakingScreen() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_query != null) ...[
          Text(
            _query!,
            textAlign: TextAlign.center,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.72),
              fontSize: 13,
              shadows: const [
                Shadow(color: Colors.black87, offset: Offset(0, 1), blurRadius: 2),
              ],
            ),
          ),
          const SizedBox(height: 10),
        ],
        Container(
          constraints: const BoxConstraints(maxWidth: 640),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.55),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
          ),
          child: Text(
            _response ?? '',
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 20,
              fontWeight: FontWeight.w400,
              height: 1.3,
            ),
          ),
        ),
        const SizedBox(height: 18),
        FilledButton.tonalIcon(
          onPressed: widget.daemonService.stopAudio,
          icon: const Icon(Icons.stop_rounded, size: 18),
          label: Text(
            AppStrings.get(
              widget.daemonService.language,
              'stop',
              fallback: 'Stop',
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDebugPanel(ColorScheme scheme) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text(
                'Debug',
                style: Theme.of(context)
                    .textTheme
                    .labelLarge
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Keys: 1-4 voice, 5-6 pages, 7 Spotify, 8 setup, F ambient, M music, D',
                  style: TextStyle(
                    color: scheme.onSurfaceVariant,
                    fontSize: 11,
                  ),
                ),
              ),
              IconButton(
                onPressed: () => setState(() => _showDebugPanel = false),
                icon: const Icon(Icons.close, size: 16),
                visualDensity: VisualDensity.compact,
                tooltip: 'Close debug panel',
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              _debugBtn('Idle (1)', () => _simulate(AssistantState.idle)),
              _debugBtn(
                'Listening (2)',
                () => _simulate(AssistantState.listening),
              ),
              _debugBtn(
                'Thinking (3)',
                () => _simulate(
                  AssistantState.thinking,
                  query: widget.daemonService.language == 'vi-VN'
                      ? 'Bật đèn phòng khách'
                      : 'Turn on living room light',
                ),
              ),
              _debugBtn(
                'Speaking (4)',
                () => _simulate(
                  AssistantState.speaking,
                  query: widget.daemonService.language == 'vi-VN'
                      ? 'Bật đèn phòng khách'
                      : 'Turn on living room light',
                  response: widget.daemonService.language == 'vi-VN'
                      ? 'Đã bật Living Room Light.'
                      : 'Turned on Living Room Light.',
                ),
              ),
              _debugBtn('Assistant (5)', () => _goToPage(0)),
              _debugBtn('Smart Home (6)', () => _goToPage(1)),
              _debugBtn(
                'Spotify (7)',
                () => _openSpotifyActivity(startInPlayer: true),
              ),
              _debugBtn(
                'Settings (8)',
                _openSettingsActivity,
              ),
              _debugBtn('Ambient (F)', _toggleFroggy),
              _debugBtn(
                'Music (M)',
                () => widget.daemonService.togglePlayback(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _debugBtn(String label, VoidCallback onPressed) {
    return ActionChip(
      label: Text(label),
      onPressed: onPressed,
      visualDensity: VisualDensity.compact,
    );
  }
}

class _KeepAlivePage extends StatefulWidget {
  final Widget child;

  const _KeepAlivePage({required this.child});

  @override
  State<_KeepAlivePage> createState() => _KeepAlivePageState();
}

class _KeepAlivePageState extends State<_KeepAlivePage>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return widget.child;
  }
}

class _MetroAppLaunchWrapper extends StatefulWidget {
  final Color backgroundColor;
  final Widget logo;
  final Widget child;

  const _MetroAppLaunchWrapper({
    required this.backgroundColor,
    required this.logo,
    required this.child,
  });

  @override
  State<_MetroAppLaunchWrapper> createState() => _MetroAppLaunchWrapperState();
}

class _MetroAppLaunchWrapperState extends State<_MetroAppLaunchWrapper>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  bool _splashGone = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1650),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _splashGone = true);
        }
      });
    _controller.forward();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;

        // 0.00..0.22: Metro 3D turnstile swing-in + logo pop
        // 0.22..0.78: Hold on splash (~0.92s)
        // 0.78..1.00: Metro 3D swing-out + reveal live app
        final enterT = Curves.easeOutExpo.transform((t / 0.22).clamp(0.0, 1.0));
        final logoEnterT =
            Curves.easeOutCubic.transform((t / 0.22).clamp(0.0, 1.0));
        final exitT =
            Curves.easeInCubic.transform(((t - 0.78) / 0.22).clamp(0.0, 1.0));
        final revealT =
            Curves.easeOutCubic.transform(((t - 0.78) / 0.22).clamp(0.0, 1.0));

        final splashOpacity = (enterT * (1.0 - exitT)).clamp(0.0, 1.0);
        final splashScale = (0.86 + 0.14 * enterT) + 0.16 * exitT;
        final splashRotateY = 0.24 * (1.0 - enterT) - 0.20 * exitT;
        final logoScale = 0.92 + 0.08 * logoEnterT;

        final appScale = _splashGone ? 1.0 : (0.93 + 0.07 * revealT);
        final appOpacity = _splashGone ? 1.0 : revealT;

        return Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: widget.backgroundColor),
            Opacity(
              opacity: appOpacity,
              child: Transform.scale(
                scale: appScale,
                child: child,
              ),
            ),
            if (!_splashGone)
              IgnorePointer(
                ignoring: t >= 0.78,
                child: Opacity(
                  opacity: splashOpacity,
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0012)
                      ..rotateY(splashRotateY)
                      ..scaleByDouble(splashScale, splashScale, 1.0, 1.0),
                    child: Container(
                      color: widget.backgroundColor,
                      child: Center(
                        child: Transform.scale(
                          scale: logoScale,
                          child: SizedBox(
                            width: 112,
                            height: 112,
                            child: widget.logo,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
      child: widget.child,
    );
  }
}

class _SettingsGearPainter extends CustomPainter {
  final Color color;

  const _SettingsGearPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 24.0, size.height / 24.0);

    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..moveTo(19.14, 12.94)
      ..relativeCubicTo(0.04, -0.3, 0.06, -0.61, 0.06, -0.94)
      ..relativeCubicTo(0, -0.32, -0.02, -0.64, -0.07, -0.94)
      ..relativeLineTo(2.03, -1.58)
      ..relativeCubicTo(0.18, -0.14, 0.23, -0.41, 0.12, -0.61)
      ..relativeLineTo(-1.92, -3.32)
      ..relativeCubicTo(-0.12, -0.22, -0.37, -0.29, -0.59, -0.22)
      ..relativeLineTo(-2.39, 0.96)
      ..relativeCubicTo(-0.5, -0.38, -1.03, -0.7, -1.62, -0.94)
      ..lineTo(14.4, 2.81)
      ..relativeCubicTo(-0.04, -0.24, -0.24, -0.41, -0.48, -0.41)
      ..relativeLineTo(-3.84, 0)
      ..relativeCubicTo(-0.24, 0, -0.43, 0.17, -0.47, 0.41)
      ..lineTo(9.25, 5.35)
      ..cubicTo(8.66, 5.59, 8.12, 5.92, 7.63, 6.29)
      ..lineTo(5.24, 5.33)
      ..relativeCubicTo(-0.22, -0.08, -0.47, 0, -0.59, 0.22)
      ..lineTo(2.74, 8.87)
      ..cubicTo(2.62, 9.08, 2.66, 9.34, 2.86, 9.48)
      ..relativeLineTo(2.03, 1.58)
      ..cubicTo(4.84, 11.36, 4.8, 11.69, 4.8, 12.0)
      ..relativeCubicTo(0, 0.31, 0.02, 0.64, 0.07, 0.94)
      ..relativeLineTo(-2.03, 1.58)
      ..relativeCubicTo(-0.18, 0.14, -0.23, 0.41, -0.12, 0.61)
      ..relativeLineTo(1.92, 3.32)
      ..relativeCubicTo(0.12, 0.22, 0.37, 0.29, 0.59, 0.22)
      ..relativeLineTo(2.39, -0.96)
      ..relativeCubicTo(0.5, 0.38, 1.03, 0.7, 1.62, 0.94)
      ..relativeLineTo(0.36, 2.54)
      ..relativeCubicTo(0.05, 0.24, 0.24, 0.41, 0.48, 0.41)
      ..relativeLineTo(3.84, 0)
      ..relativeCubicTo(0.24, 0, 0.44, -0.17, 0.47, -0.41)
      ..relativeLineTo(0.36, -2.54)
      ..relativeCubicTo(0.59, -0.24, 1.13, -0.56, 1.62, -0.94)
      ..relativeLineTo(2.39, 0.96)
      ..relativeCubicTo(0.22, 0.08, 0.47, 0, 0.59, -0.22)
      ..relativeLineTo(1.92, -3.32)
      ..relativeCubicTo(0.12, -0.22, 0.07, -0.47, -0.12, -0.61)
      ..lineTo(19.14, 12.94)
      ..close()
      ..addOval(Rect.fromCircle(center: const Offset(12, 12), radius: 3.6));

    canvas.drawPath(path, Paint()..color = color);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_SettingsGearPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _SpotifyLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 512.0, size.height / 512.0);

    canvas.drawCircle(
      const Offset(256, 256),
      192,
      Paint()..color = const Color(0xFF1ED760),
    );

    void drawWave(Path path, double strokeWidth) {
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
    }

    drawWave(
      Path()
        ..moveTo(141, 195)
        ..relativeCubicTo(75, -20, 164, -15, 238, 24),
      36,
    );
    drawWave(
      Path()
        ..moveTo(152, 257)
        ..relativeCubicTo(61, -17, 144, -13, 203, 24),
      31,
    );
    drawWave(
      Path()
        ..moveTo(156, 315)
        ..relativeCubicTo(54, -12, 116, -17, 178, 20),
      24,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
