//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import '../services/daemon_config.dart';
import '../theme.dart';
import 'froggy_ambient_view.dart';
import 'glowing_border.dart';
import 'setup_wizard.dart';
import 'smarthome_grid.dart';
import 'spotify_car_thing.dart';

class AssistantScreen extends StatefulWidget {
  final DaemonService daemonService;
  final DisplaySettings displaySettings;

  const AssistantScreen({
    super.key,
    required this.daemonService,
    this.displaySettings = const DisplaySettings(),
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
  bool _setupRequired = false;
  bool _enableFroggy = true;
  bool _dimmed = false;
  bool _blanked = false;

  Timer? _dimTimer;
  Timer? _blankTimer;

  late final FocusNode _shortcutFocus;
  late PageController _pageController;
  int _currentPage = 0;
  StreamSubscription<AssistantEvent>? _eventsSubscription;
  StreamSubscription<String>? _languageSubscription;

  void _checkFirstBoot() {
    try {
      final settings = loadAssistantSettings();
      // Ollama needs no key, so a reachable endpoint counts as configured.
      final hasProvider = settings.hasGeminiApiKey ||
          settings.hasGoogleRefreshToken ||
          settings.hasOpenAiApiKey ||
          settings.hasGroqApiKey ||
          (settings.llmProvider == 'local' && settings.hasLocalOllamaEndpoint);
      _setupRequired = !hasProvider;
      _showSetupWizard = _setupRequired;
    } catch (_) {
      _setupRequired = true;
      _showSetupWizard = true;
    }
  }

  @override
  void initState() {
    super.initState();
    _checkFirstBoot();
    _pageController = PageController();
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

      if (event.state == AssistantState.listening ||
          event.state == AssistantState.speaking) {
        if (_currentPage != 0 && _pageController.hasClients) {
          _pageController.animateToPage(
            0,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOutCubic,
          );
        }
      }
    });

    _languageSubscription = widget.daemonService.languageEvents.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _dimTimer?.cancel();
    _blankTimer?.cancel();
    _shortcutFocus.dispose();
    _pageController.dispose();
    _eventsSubscription?.cancel();
    _languageSubscription?.cancel();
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

  void _goToPage(int page) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 350),
        curve: Curves.easeOutCubic,
      );
    }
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

  void _openSpotifyActivity({bool startInPlayer = false}) {
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            SpotifyCarThingActivity(
          daemonService: widget.daemonService,
          startInPlayer: startInPlayer,
          onConfigure: () {
            Navigator.of(context).pop();
            if (mounted) {
              setState(() => _showSetupWizard = true);
            }
          },
        ),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          const begin = Offset(0.0, 1.0);
          const end = Offset.zero;
          const curve = Curves.easeOutCubic;
          final tween =
              Tween(begin: begin, end: end).chain(CurveTween(curve: curve));
          return SlideTransition(
            position: animation.drive(tween),
            child: child,
          );
        },
      ),
    );
  }

  void _toggleLanguage() {
    final next = widget.daemonService.language == 'vi-VN' ? 'en-US' : 'vi-VN';
    widget.daemonService.setLanguage(next);
  }

  void _handleShortcut(KeyEvent event) {
    if (event is! KeyDownEvent) return;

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
      setState(() => _showSetupWizard = !_showSetupWizard);
    } else if (event.logicalKey == LogicalKeyboardKey.keyF) {
      setState(() => _enableFroggy = !_enableFroggy);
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
          backgroundColor: Colors.black,
          body: Stack(
            children: [
              Positioned.fill(
                child: Visibility(
                  visible: !_blanked,
                  maintainState: true,
                  // Stop every ticker (border glow, waveform, Flare actor)
                  // while the screen is dimmed or blanked.
                  child: TickerMode(
                    enabled: !_blanked && !_dimmed,
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: GlowingAssistantBorder(
                              state: _state,
                              cornerRadius: 32,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(32),
                                child: _showSetupWizard
                                    ? _buildSetupWizard()
                                    : PageView(
                                        controller: _pageController,
                                        onPageChanged: (page) => setState(
                                          () => _currentPage = page,
                                        ),
                                        children: [
                                          TickerMode(
                                            enabled: _currentPage == 0,
                                            child: _buildAssistantPage(),
                                          ),
                                          TickerMode(
                                            enabled: _currentPage == 1,
                                            child: DecoratedBox(
                                              decoration: BoxDecoration(
                                                gradient: LinearGradient(
                                                  begin: Alignment.topLeft,
                                                  end: Alignment.bottomRight,
                                                  colors: [
                                                    scheme.surfaceContainerLow,
                                                    scheme
                                                        .surfaceContainerLowest,
                                                  ],
                                                ),
                                              ),
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.fromLTRB(
                                                  0,
                                                  52,
                                                  0,
                                                  12,
                                                ),
                                                child: SmartHomeGridWidget(
                                                  daemonService:
                                                      widget.daemonService,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                              ),
                            ),
                          ),
                        ),
                        _buildTopBar(scheme),
                        if (_showDebugPanel)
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

  Widget _buildTopBar(ColorScheme scheme) {
    final rightActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _languageButton(),
        const SizedBox(width: 4),
        _topIconButton(
          icon: _enableFroggy ? Icons.park : Icons.park_outlined,
          tooltip: 'Toggle ambient scene (F)',
          color: _enableFroggy ? DaqiaoTheme.googleGreen : null,
          onPressed: () => setState(() => _enableFroggy = !_enableFroggy),
        ),
        const SizedBox(width: 4),
        _topIconButton(
          icon: Icons.settings_outlined,
          tooltip: 'Setup (8)',
          color: _showSetupWizard ? scheme.primary : null,
          onPressed: () => setState(() => _showSetupWizard = !_showSetupWizard),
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
                child: _ConnectionPill(daemonService: widget.daemonService),
              ),
              if (!_showSetupWizard)
                _PageSwitcher(
                  currentPage: _currentPage,
                  onSelected: _goToPage,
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

  Widget _languageButton() {
    return TextButton(
      onPressed: _toggleLanguage,
      style: TextButton.styleFrom(
        foregroundColor: Colors.white,
        backgroundColor: Colors.black.withValues(alpha: 0.28),
        minimumSize: const Size(40, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const StadiumBorder(),
        textStyle: const TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
        ),
      ),
      child: Text(
        widget.daemonService.language == 'vi-VN' ? 'VI' : 'EN',
      ),
    );
  }

  Widget _topIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    Color? color,
  }) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      iconSize: 20,
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        backgroundColor: Colors.black.withValues(alpha: 0.28),
        foregroundColor: color ?? Colors.white.withValues(alpha: 0.8),
        minimumSize: const Size(40, 40),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: const CircleBorder(),
      ),
      icon: Icon(icon),
    );
  }

  void _finishSetup() {
    if (!mounted) return;
    setState(() {
      _setupRequired = false;
      _showSetupWizard = false;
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
    final content = Padding(
      padding: const EdgeInsets.all(28),
      child: _buildCenterContent(),
    );

    if (!_enableFroggy) {
      return DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF14171C), Color(0xFF050608)],
          ),
        ),
        child: Center(child: content),
      );
    }

    return FroggyAmbientView(overlayContent: Center(child: content));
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
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        RepaintBoundary(
          child: _AmbientClock(language: widget.daemonService.language),
        ),
        const SizedBox(height: 10),
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 6,
          children: [
            _buildTemperaturePill(),
            _TimerPill(
              daemonService: widget.daemonService,
              onTap: _openTimerSheet,
            ),
            _GlassPill(
              icon: Icons.add_alarm,
              iconColor: DaqiaoTheme.googleYellow,
              onTap: _openTimerSheet,
              child: Text(
                'Timer',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        SpotifyHomeWidget(
          daemonService: widget.daemonService,
          onTap: () => _openSpotifyActivity(),
        ),
        const SizedBox(height: 16),
        _buildGoogleDots(),
      ],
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
                Shadow(color: Colors.black87, blurRadius: 8),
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
          label: const Text('Stop'),
        ),
      ],
    );
  }

  Widget _buildGoogleDots() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(4, (index) {
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 5),
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: DaqiaoTheme.googleColors[index].withValues(alpha: 0.9),
          ),
        );
      }),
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
                'Setup (8)',
                () => setState(() => _showSetupWizard = !_showSetupWizard),
              ),
              _debugBtn(
                'Ambient (F)',
                () => setState(() => _enableFroggy = !_enableFroggy),
              ),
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

class _GlassPill extends StatelessWidget {
  final Widget child;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onTap;

  const _GlassPill({
    required this.child,
    this.icon,
    this.iconColor,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final pill = Container(
      constraints: const BoxConstraints(maxWidth: 560),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 14, color: iconColor ?? Colors.white70),
            const SizedBox(width: 6),
          ],
          Flexible(child: child),
        ],
      ),
    );

    if (onTap == null) return pill;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: pill,
    );
  }
}

class _TimerPill extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback onTap;

  const _TimerPill({
    required this.daemonService,
    required this.onTap,
  });

  @override
  State<_TimerPill> createState() => _TimerPillState();
}

class _TimerPillState extends State<_TimerPill> {
  late List<ActiveTimer> _timers;
  StreamSubscription<List<ActiveTimer>>? _subscription;
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _timers = widget.daemonService.timers;
    _subscription = widget.daemonService.timerEvents.listen((timers) {
      if (!mounted) return;
      setState(() => _timers = timers);
      _syncTicker();
    });
    _syncTicker();
  }

  void _syncTicker() {
    if (_timers.isEmpty) {
      _ticker?.cancel();
      _ticker = null;
      return;
    }
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _ticker?.cancel();
    super.dispose();
  }

  String _formatRemaining(int seconds) => _formatTimerRemaining(seconds);

  @override
  Widget build(BuildContext context) {
    if (_timers.isEmpty) return const SizedBox.shrink();

    var nearest = _timers.first;
    for (final timer in _timers) {
      if (timer.triggerAtEpoch < nearest.triggerAtEpoch) {
        nearest = timer;
      }
    }

    final remaining = nearest.remainingSeconds(DateTime.now());
    final extra = _timers.length > 1 ? '  +${_timers.length - 1}' : '';

    return RepaintBoundary(
      child: _GlassPill(
        icon: Icons.timer_outlined,
        iconColor: DaqiaoTheme.googleYellow,
        onTap: widget.onTap,
        child: Text(
          '${_formatRemaining(remaining)}$extra',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.9),
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

String _formatTimerRemaining(int seconds) {
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  final secs = seconds % 60;
  final mm = minutes.toString().padLeft(2, '0');
  final ss = secs.toString().padLeft(2, '0');
  if (hours > 0) {
    return '${hours.toString().padLeft(2, '0')}:$mm:$ss';
  }
  return '$mm:$ss';
}

class _TimerSheet extends StatefulWidget {
  final DaemonService daemonService;

  const _TimerSheet({required this.daemonService});

  @override
  State<_TimerSheet> createState() => _TimerSheetState();
}

class _TimerSheetState extends State<_TimerSheet> {
  Timer? _ticker;

  @override
  void initState() {
    super.initState();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return StreamBuilder<List<ActiveTimer>>(
      stream: widget.daemonService.timerEvents,
      initialData: widget.daemonService.timers,
      builder: (context, snapshot) {
        final timers = snapshot.data ?? const <ActiveTimer>[];
        return SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Timers',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final minutes in const [1, 5, 10, 15, 30])
                      ActionChip(
                        avatar: const Icon(Icons.add, size: 16),
                        label: Text('$minutes min'),
                        onPressed: () =>
                            widget.daemonService.setTimer(minutes * 60),
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                if (timers.isEmpty)
                  Text(
                    'No active timers',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  )
                else
                  for (final timer in timers)
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(
                        Icons.timer_outlined,
                        color: DaqiaoTheme.googleYellow,
                      ),
                      title: Text(timer.label),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _formatTimerRemaining(
                              timer.remainingSeconds(DateTime.now()),
                            ),
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontFeatures: const [
                                ui.FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: 'Cancel',
                            onPressed: () =>
                                widget.daemonService.cancelTimer(timer.id),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _AmbientClock extends StatefulWidget {
  final String language;

  const _AmbientClock({required this.language});

  @override
  State<_AmbientClock> createState() => _AmbientClockState();
}

class _AmbientClockState extends State<_AmbientClock> {
  late DateTime _now;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    _scheduleTick();
  }

  void _scheduleTick() {
    _timer?.cancel();
    final now = DateTime.now();
    final nextMinute =
        DateTime(now.year, now.month, now.day, now.hour, now.minute + 1);
    _timer = Timer(nextMinute.difference(now), () {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
      _scheduleTick();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _formatDate(DateTime dt) {
    final isVi = widget.language == 'vi-VN';
    const viDays = [
      'Thứ Hai',
      'Thứ Ba',
      'Thứ Tư',
      'Thứ Năm',
      'Thứ Sáu',
      'Thứ Bảy',
      'Chủ Nhật',
    ];
    const enDays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    const enMonths = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];

    final weekday = dt.weekday - 1;
    if (isVi) {
      return '${viDays[weekday]}, ${dt.day} thg ${dt.month}';
    }
    return '${enDays[weekday]}, ${enMonths[dt.month - 1]} ${dt.day}';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _formatTime(_now),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 64,
            fontWeight: FontWeight.w300,
            letterSpacing: -2.0,
            height: 1.0,
            shadows: [
              Shadow(color: Colors.black54, blurRadius: 14),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _formatDate(_now),
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.85),
            fontSize: 14,
            fontWeight: FontWeight.w500,
            letterSpacing: 0.2,
            shadows: const [
              Shadow(color: Colors.black54, blurRadius: 10),
            ],
          ),
        ),
      ],
    );
  }
}

class _ListeningWaveform extends StatefulWidget {
  const _ListeningWaveform();

  @override
  State<_ListeningWaveform> createState() => _ListeningWaveformState();
}

class _ListeningWaveformState extends State<_ListeningWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: CustomPaint(
        size: const Size(72, 40),
        painter: _WaveformPainter(_controller),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final Animation<double> animation;

  _WaveformPainter(this.animation) : super(repaint: animation);

  static const _barCount = 7;
  static const _barWidth = 4.5;
  static const _gap = 5.0;

  @override
  void paint(Canvas canvas, Size size) {
    final totalWidth = _barCount * _barWidth + (_barCount - 1) * _gap;
    final startX = (size.width - totalWidth) / 2;
    final progress = animation.value;
    final rect = Offset.zero & size;

    final colors = DaqiaoTheme.googleColors;
    final glowShader = LinearGradient(
      colors: [for (final color in colors) color.withValues(alpha: 0.14)],
      stops: const [0.0, 0.34, 0.66, 1.0],
    ).createShader(rect);
    final coreShader = LinearGradient(
      colors: colors,
      stops: const [0.0, 0.34, 0.66, 1.0],
    ).createShader(rect);

    final glowPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = glowShader;
    final corePaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = coreShader;

    for (var i = 0; i < _barCount; i++) {
      final phase = progress * 2 * math.pi + i * 0.62;
      final energy = 0.24 + 0.64 * (0.5 + 0.5 * math.sin(phase));
      final height = size.height * energy;
      final x = startX + i * (_barWidth + _gap);
      final radius = Radius.circular(_barWidth / 2);

      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x - 2.0,
            (size.height - height) / 2 - 2.0,
            _barWidth + 4.0,
            height + 4.0,
          ),
          Radius.circular((_barWidth + 4.0) / 2),
        ),
        glowPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            x,
            (size.height - height) / 2,
            _barWidth,
            height,
          ),
          radius,
        ),
        corePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) {
    return oldDelegate.animation != animation;
  }
}

class _ConnectionPill extends StatelessWidget {
  final DaemonService daemonService;

  const _ConnectionPill({required this.daemonService});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: daemonService.connection,
      builder: (context, connected, _) {
        return _GlassPill(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: connected
                      ? DaqiaoTheme.googleGreen
                      : DaqiaoTheme.googleYellow,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                connected ? 'Connected' : 'Standalone',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.75),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _PageSwitcher extends StatelessWidget {
  final int currentPage;
  final ValueChanged<int> onSelected;

  const _PageSwitcher({
    required this.currentPage,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final showLabels = MediaQuery.sizeOf(context).width >= 620;

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.32),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            scheme,
            index: 0,
            icon: Icons.mic_none_rounded,
            label: 'Assistant',
            showLabel: showLabels,
          ),
          const SizedBox(width: 2),
          _segment(
            scheme,
            index: 1,
            icon: Icons.home_outlined,
            label: 'Home',
            showLabel: showLabels,
          ),
        ],
      ),
    );
  }

  Widget _segment(
    ColorScheme scheme, {
    required int index,
    required IconData icon,
    required String label,
    required bool showLabel,
  }) {
    final selected = currentPage == index;
    final foreground = selected
        ? scheme.onPrimaryContainer
        : Colors.white.withValues(alpha: 0.7);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: InkWell(
        onTap: () => onSelected(index),
        customBorder: const StadiumBorder(),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(
              horizontal: showLabel ? 12 : 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? scheme.primaryContainer : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: foreground),
              if (showLabel) ...[
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    color: foreground,
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
