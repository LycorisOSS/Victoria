//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'models/assistant_state.dart';

import 'services/app_strings.dart';
import 'services/daemon_client.dart';
import 'services/daemon_config.dart';
import 'services/display_scale.dart';
import 'theme.dart';
import 'widgets/assistant_overlay.dart';
import 'widgets/assistant_screen.dart';
import 'widgets/virtual_keyboard.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppStrings.preload();

  // Bound decoded image cache to 40 MB to prevent heap pressure on embedded systems
  PaintingBinding.instance.imageCache.maximumSizeBytes = 40 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 20;

  String? hostOverride;
  int? portOverride;
  String? authTokenOverride;
  String? configPath;
  bool simulateMode = Platform.environment['VICTORIA_SIMULATE'] == '1';

  for (int i = 0; i < args.length; i++) {
    if (args[i] == '--host' && i + 1 < args.length) {
      hostOverride = args[++i];
    } else if (args[i] == '--port' && i + 1 < args.length) {
      portOverride = int.tryParse(args[++i]);
    } else if (args[i] == '--auth-token' && i + 1 < args.length) {
      authTokenOverride = args[++i];
    } else if (args[i] == '--config' && i + 1 < args.length) {
      configPath = args[++i];
    } else if (args[i] == '--simulate') {
      simulateMode = true;
    }
  }

  activeConfigPath = configPath;
  final settings = loadDaemonConnectionSettings(configPath: configPath);
  final displaySettings = loadDisplaySettings(configPath: configPath);
  final assistantSettings = loadAssistantSettings(configPath: configPath);

  final daemonService = DaemonService(
    host: hostOverride ?? settings.host,
    port: portOverride ?? settings.port,
    authToken: authTokenOverride ?? settings.authToken,
    initialLanguage: assistantSettings.guiLanguage,
    simulate: simulateMode,
  );
  if (assistantSettings.userName.isNotEmpty) {
    daemonService.userName = assistantSettings.userName;
  }
  daemonService.start();

  if (Platform.environment['VICTORIA_DEBUG_KEYS'] == '1' ||
      Platform.environment['VICTORIA_PERF_LOG'] == '1') {
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final t in timings) {
        final totalMs = t.totalSpan.inMilliseconds;
        if (totalMs > 24) {
          debugPrint(
            '[WARN] Slow frame: build=${t.buildDuration.inMilliseconds}ms '
            'raster=${t.rasterDuration.inMilliseconds}ms total=${totalMs}ms',
          );
        }
      }
    });
  }

  runApp(
    VictoriaApp(daemonService: daemonService, displaySettings: displaySettings),
  );
}

class VictoriaApp extends StatefulWidget {
  final DaemonService daemonService;
  final DisplaySettings displaySettings;

  const VictoriaApp({
    super.key,
    required this.daemonService,
    this.displaySettings = const DisplaySettings(),
  });

  @override
  State<VictoriaApp> createState() => _VictoriaAppState();
}

class _VictoriaAppState extends State<VictoriaApp> {
  late final ValueNotifier<DisplayScaleConfig> _displayScaleNotifier;
  late final ValueNotifier<DisplaySettings> _displaySettingsNotifier;

  @override
  void initState() {
    super.initState();
    _displayScaleNotifier = ValueNotifier<DisplayScaleConfig>(
      loadDisplayScaleConfig(fallback: widget.displaySettings),
    );
    _displaySettingsNotifier = ValueNotifier<DisplaySettings>(
      widget.displaySettings,
    );
  }

  @override
  void dispose() {
    _displayScaleNotifier.dispose();
    _displaySettingsNotifier.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DisplaySettingsScope(
      notifier: _displaySettingsNotifier,
      child: DisplayScaleScope(
        notifier: _displayScaleNotifier,
        child: MaterialApp(
          title: 'Victoria Assistant',
          debugShowCheckedModeBanner: false,
          theme: VictoriaTheme.dark(),
          builder: (context, child) => ValueListenableBuilder<DisplaySettings>(
            valueListenable: _displaySettingsNotifier,
            builder: (context, displaySettings, _) => IdleScreenGuard(
              displaySettings: displaySettings,
              daemonService: widget.daemonService,
              child: ValueListenableBuilder<DisplayScaleConfig>(
                valueListenable: _displayScaleNotifier,
                builder: (context, scaleConfig, _) => DisplayScaleViewport(
                  config: scaleConfig,
                  child: Overlay(
                    initialEntries: [
                      OverlayEntry(
                        builder: (_) => VirtualKeyboardHost(
                          child: AssistantOverlayHost(
                            daemonService: widget.daemonService,
                            child: child ?? const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          home: AssistantScreen(
            daemonService: widget.daemonService,
            displaySettings: widget.displaySettings,
          ),
        ),
      ),
    );
  }
}

class DisplaySettingsScope
    extends InheritedNotifier<ValueNotifier<DisplaySettings>> {
  const DisplaySettingsScope({
    super.key,
    required ValueNotifier<DisplaySettings> super.notifier,
    required super.child,
  });

  static ValueNotifier<DisplaySettings>? maybeNotifierOf(BuildContext context) {
    return context
        .getInheritedWidgetOfExactType<DisplaySettingsScope>()
        ?.notifier;
  }
}

class _IdleScreenScope extends InheritedWidget {
  final bool isDimmed;
  final bool isBlanked;
  final void Function({bool wake}) registerActivity;

  const _IdleScreenScope({
    required this.isDimmed,
    required this.isBlanked,
    required this.registerActivity,
    required super.child,
  });

  bool get isDimmedOrBlanked => isDimmed || isBlanked;

  @override
  bool updateShouldNotify(_IdleScreenScope oldWidget) {
    return isDimmed != oldWidget.isDimmed || isBlanked != oldWidget.isBlanked;
  }
}

class IdleScreenGuard extends StatefulWidget {
  final DisplaySettings displaySettings;
  final DaemonService daemonService;
  final Widget child;

  const IdleScreenGuard({
    super.key,
    required this.displaySettings,
    required this.daemonService,
    required this.child,
  });

  static bool isDimmedOrBlankedOf(BuildContext context) {
    return context
            .getInheritedWidgetOfExactType<_IdleScreenScope>()
            ?.isDimmedOrBlanked ??
        false;
  }

  static void registerActivityOf(BuildContext context, {bool wake = false}) {
    context.getInheritedWidgetOfExactType<_IdleScreenScope>()?.registerActivity(
      wake: wake,
    );
  }

  @override
  State<IdleScreenGuard> createState() => _IdleScreenGuardState();
}

class _IdleScreenGuardState extends State<IdleScreenGuard> {
  bool _dimmed = false;
  bool _blanked = false;
  Timer? _dimTimer;
  Timer? _blankTimer;
  StreamSubscription<AssistantEvent>? _eventsSubscription;
  StreamSubscription<UsbStorageState>? _usbSubscription;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_handleGlobalKey);
    _scheduleIdleTimers();
    _eventsSubscription = widget.daemonService.events.listen((event) {
      if (!mounted) return;
      _registerActivity(
        wake:
            widget.displaySettings.wakeOnVoice &&
            event.state != AssistantState.idle,
      );
    });
    _usbSubscription = widget.daemonService.usbStorageEvents.listen((usb) {
      if (!mounted) return;
      if (usb.mounted) {
        _registerActivity(wake: true);
      }
    });
  }

  @override
  void didUpdateWidget(covariant IdleScreenGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.displaySettings.dimAfterSeconds !=
            widget.displaySettings.dimAfterSeconds ||
        oldWidget.displaySettings.blankAfterSeconds !=
            widget.displaySettings.blankAfterSeconds) {
      if (widget.displaySettings.dimAfterSeconds == 0 && _dimmed) {
        _dimmed = false;
      }
      if (widget.displaySettings.blankAfterSeconds == 0 && _blanked) {
        _blanked = false;
      }
      _scheduleIdleTimers();
    }
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_handleGlobalKey);
    _dimTimer?.cancel();
    _blankTimer?.cancel();
    _eventsSubscription?.cancel();
    _usbSubscription?.cancel();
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

  @override
  Widget build(BuildContext context) {
    return _IdleScreenScope(
      isDimmed: _dimmed,
      isBlanked: _blanked,
      registerActivity: _registerActivity,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => _registerActivity(wake: true),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Visibility(
              visible: !_blanked,
              maintainState: true,
              child: TickerMode(
                enabled: !_blanked && !_dimmed,
                child: widget.child,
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
    );
  }
}
