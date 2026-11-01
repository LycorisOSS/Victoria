//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import 'froggy_ambient_view.dart';
import 'glowing_border.dart';
import 'media_card.dart';
import 'setup_wizard.dart';
import 'smarthome_grid.dart';
import 'spotify_car_thing.dart';

class AssistantScreen extends StatefulWidget {
  final DaemonService daemonService;

  const AssistantScreen({
    super.key,
    required this.daemonService,
  });

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen>
    with TickerProviderStateMixin {
  AssistantState _state = AssistantState.idle;
  String? _query;
  String? _response;
  bool _showDebugPanel = false;
  bool _showSetupWizard = false;
  bool _enableFroggy = true;

  late PageController _pageController;
  int _currentPage = 0;
  StreamSubscription<AssistantEvent>? _eventsSubscription;
  StreamSubscription<String>? _languageSubscription;

  late DateTime _currentTime;
  Timer? _clockTimer;
  late AnimationController _waveController;

  static const List<Color> _googleColors = [
    Color(0xFF4285F4),
    Color(0xFFEA4335),
    Color(0xFFFBBC05),
    Color(0xFF34A853),
  ];

  void _checkFirstBoot() {
    try {
      final home = Platform.environment['HOME'] ?? '';
      final setupFile = File(
        home.isNotEmpty
            ? '$home/.config/daqiao/.setup_done'
            : '/tmp/.daqiao_setup_done',
      );
      if (!setupFile.existsSync()) {
        _showSetupWizard = true;
      }
    } catch (_) {}
  }

  void _markSetupComplete() {
    try {
      final home = Platform.environment['HOME'] ?? '';
      final configDir = Directory(
        home.isNotEmpty ? '$home/.config/daqiao' : '/tmp',
      );
      if (!configDir.existsSync()) {
        configDir.createSync(recursive: true);
      }
      final setupFile = File('${configDir.path}/.setup_done');
      setupFile.writeAsStringSync(DateTime.now().toIso8601String());
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _checkFirstBoot();
    _currentTime = DateTime.now();
    _pageController = PageController();

    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        setState(() => _currentTime = DateTime.now());
      }
    });

    _waveController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    );

    _eventsSubscription = widget.daemonService.events.listen((event) {
      if (mounted) {
        setState(() {
          _state = event.state;
          _query = event.query;
          _response = event.response;
        });

        if (event.state == AssistantState.listening) {
          if (!_waveController.isAnimating) {
            _waveController.repeat();
          }
        } else {
          if (_waveController.isAnimating) {
            _waveController.stop();
          }
        }

        if (event.state == AssistantState.listening ||
            event.state == AssistantState.speaking) {
          if (_showSetupWizard) {
            setState(() => _showSetupWizard = false);
          }
          if (_currentPage != 0 && _pageController.hasClients) {
            _pageController.animateToPage(
              0,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
            );
          }
        }
      }
    });

    _languageSubscription = widget.daemonService.languageEvents.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    _waveController.dispose();
    _pageController.dispose();
    _eventsSubscription?.cancel();
    _languageSubscription?.cancel();
    super.dispose();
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

  void _openSpotifyActivity({bool startInPlayer = false}) {
    Navigator.of(context).push(
      PageRouteBuilder(
        pageBuilder: (context, animation, secondaryAnimation) =>
            SpotifyCarThingActivity(
          daemonService: widget.daemonService,
          startInPlayer: startInPlayer,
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

  String _formatTime(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  String _formatDate(DateTime dt) {
    final isVi = widget.daemonService.language == 'vi-VN';
    const viDays = [
      'Thứ Hai',
      'Thứ Ba',
      'Thứ Tư',
      'Thứ Năm',
      'Thứ Sáu',
      'Thứ Bảy',
      'Chủ Nhật'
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
      'Dec'
    ];

    final weekday = dt.weekday - 1;
    if (isVi) {
      return '${viDays[weekday]}, ${dt.day} thg ${dt.month}';
    } else {
      return '${enDays[weekday]}, ${enMonths[dt.month - 1]} ${dt.day}';
    }
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardListener(
      focusNode: FocusNode()..requestFocus(),
      onKeyEvent: (event) {
        if (event is KeyDownEvent) {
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
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            // Glowing RGBY Border Frame
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: GlowingAssistantBorder(
                  state: _state,
                  cornerRadius: 36.0,
                  child: _showSetupWizard
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(16, 44, 16, 20),
                          child: SetupWizardWidget(
                            daemonService: widget.daemonService,
                            onFinish: () {
                              _markSetupComplete();
                              setState(() => _showSetupWizard = false);
                              final isVi = widget.daemonService.language.startsWith('vi');
                              final name = widget.daemonService.userName;
                              final greeting = (name != null && name.isNotEmpty)
                                  ? (isVi
                                      ? 'Xin chào $name! Thiết bị đã sẵn sàng sử dụng.'
                                      : 'Hello $name! Your assistant is ready to use.')
                                  : (isVi
                                      ? 'Xin chào! Thiết bị đã sẵn sàng sử dụng.'
                                      : 'Hello! Your assistant is ready to use.');
                              widget.daemonService.simulateState(
                                AssistantState.speaking,
                                response: greeting,
                              );
                            },
                            onCancel: () {
                              _markSetupComplete();
                              setState(() => _showSetupWizard = false);
                            },
                          ),
                        )
                      : PageView(
                          controller: _pageController,
                          onPageChanged: (page) =>
                              setState(() => _currentPage = page),
                          children: [
                            // Page 0: Voice Assistant Core with Froggy Ambient Backdrop
                            ClipRRect(
                              borderRadius: BorderRadius.circular(36),
                              child: _enableFroggy
                                  ? FroggyAmbientView(
                                      overlayContent: Center(
                                        child: Padding(
                                          padding: const EdgeInsets.all(32.0),
                                          child: _buildCenterContent(),
                                        ),
                                      ),
                                    )
                                  : Center(
                                      child: Padding(
                                        padding: const EdgeInsets.all(32.0),
                                        child: _buildCenterContent(),
                                      ),
                                    ),
                            ),
                            // Page 1: Smart Home Dashboard
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 52, 16, 32),
                              child: SmartHomeGridWidget(
                                daemonService: widget.daemonService,
                              ),
                            ),
                          ],
                        ),
                ),
              ),
            ),

            // Top Status Bar
            Positioned(
              top: 24,
              left: 28,
              right: 28,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: widget.daemonService.isConnected
                              ? const Color(0xFF34A853)
                              : const Color(0xFFFBBC05),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        widget.daemonService.isConnected
                            ? 'Connected'
                            : 'Standalone',
                        style: TextStyle(
                          color: Colors.white.withOpacity(0.4),
                          fontSize: 12,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                  // Page Indicators
                  if (!_showSetupWizard)
                    Row(
                      children: [
                        _pageDot(0, Icons.mic),
                        const SizedBox(width: 8),
                        _pageDot(1, Icons.home_outlined),
                      ],
                    ),
                  // Top right actions: Language chip, Froggy toggle, Setup wizard, Debug panel
                  Row(
                    children: [
                      GestureDetector(
                        onTap: _toggleLanguage,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.white.withOpacity(0.15),
                            ),
                          ),
                          child: Text(
                            widget.daemonService.language == 'vi-VN'
                                ? 'VI'
                                : 'EN',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        icon: Icon(
                          _enableFroggy ? Icons.park : Icons.park_outlined,
                          size: 16,
                          color: _enableFroggy
                              ? const Color(0xFF34A853)
                              : Colors.white.withOpacity(0.35),
                        ),
                        onPressed: () => setState(
                          () => _enableFroggy = !_enableFroggy,
                        ),
                        tooltip: 'Toggle Froggy Ambient (Key: F)',
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.auto_fix_high,
                          size: 16,
                          color: _showSetupWizard
                              ? const Color(0xFF4285F4)
                              : Colors.white.withOpacity(0.35),
                        ),
                        onPressed: () => setState(
                          () => _showSetupWizard = !_showSetupWizard,
                        ),
                        tooltip: 'Setup Wizard (Key: 8)',
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.tune,
                          size: 16,
                          color: Colors.white.withOpacity(0.35),
                        ),
                        onPressed: () =>
                            setState(() => _showDebugPanel = !_showDebugPanel),
                        tooltip: 'Toggle Debug Panel (Key: D)',
                      ),
                    ],
                  ),
                ],
              ),
            ),

            // Bottom Desktop Debug Simulator Panel
            if (_showDebugPanel)
              Positioned(
                bottom: 24,
                left: 24,
                right: 24,
                child: _buildDebugPanel(),
              ),
          ],
        ),
      ),
    );
  }

  Widget _pageDot(int index, IconData icon) {
    final isSelected = _currentPage == index;
    return GestureDetector(
      onTap: () => _goToPage(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: isSelected
              ? const Color(0xFF4285F4).withOpacity(0.3)
              : Colors.transparent,
        ),
        child: Icon(
          icon,
          size: 14,
          color: isSelected
              ? const Color(0xFF4285F4)
              : Colors.white.withOpacity(0.3),
        ),
      ),
    );
  }

  Widget _buildCenterContent() {
    switch (_state) {
      case AssistantState.idle:
        return _buildAmbientIdleScreen();

      case AssistantState.listening:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildListeningWaveform(),
            const SizedBox(height: 24),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.5),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                widget.daemonService.language == 'vi-VN'
                    ? 'Đang lắng nghe...'
                    : 'Listening...',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w400,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        );

      case AssistantState.thinking:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_query != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.55),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  '"$_query"',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.9),
                    fontSize: 15,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
              const SizedBox(height: 16),
            ],
            const SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                valueColor: AlwaysStoppedAnimation<Color>(Color(0xFF4285F4)),
              ),
            ),
          ],
        );

      case AssistantState.speaking:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_query != null) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  _query!,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.75),
                    fontSize: 13,
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.6),
                borderRadius: BorderRadius.circular(16),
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
          ],
        );
    }
  }

  Widget _buildAmbientIdleScreen() {
    final tempSensor = widget.daemonService.devices.cast<SmartHomeDeviceState?>().firstWhere(
      (d) => d?.id == 'sensor.temperature',
      orElse: () => null,
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _formatTime(_currentTime),
          style: const TextStyle(
            color: Colors.white,
            fontSize: 50,
            fontWeight: FontWeight.w200,
            letterSpacing: -1.0,
            height: 1.0,
            shadows: [
              Shadow(
                color: Colors.black87,
                blurRadius: 10,
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text(
          _formatDate(_currentTime),
          style: TextStyle(
            color: Colors.white.withOpacity(0.85),
            fontSize: 13,
            fontWeight: FontWeight.w400,
            shadows: const [
              Shadow(
                color: Colors.black87,
                blurRadius: 8,
              ),
            ],
          ),
        ),
        if (tempSensor != null) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.4),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(0.12)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.thermostat,
                  size: 12,
                  color: Color(0xFF34A853),
                ),
                const SizedBox(width: 4),
                Text(
                  '${tempSensor.state}°C • Living Room',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.85),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),
        SpotifyHomeWidget(
          daemonService: widget.daemonService,
          onTap: () => _openSpotifyActivity(),
        ),
        const SizedBox(height: 14),
        _buildGoogleDots(opacity: 0.8),
      ],
    );
  }

  Widget _buildListeningWaveform() {
    return AnimatedBuilder(
      animation: _waveController,
      builder: (context, _) {
        final phase = _waveController.value * 2 * 3.14159;
        return Row(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: List.generate(4, (index) {
            final sinVal = (0.5 + 0.5 * (1.0 + (index * 0.7) + phase).abs() % 1.0);
            final height = 12.0 + (sinVal * 20.0);

            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 5),
              width: 8,
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: _googleColors[index],
                boxShadow: [
                  BoxShadow(
                    color: _googleColors[index].withOpacity(0.6),
                    blurRadius: 10,
                    spreadRadius: 1,
                  ),
                ],
              ),
            );
          }),
        );
      },
    );
  }

  Widget _buildGoogleDots({double opacity = 1.0, bool expanded = false}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(4, (index) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          margin: EdgeInsets.symmetric(horizontal: expanded ? 8.0 : 4.0),
          width: expanded ? 12 : 8,
          height: expanded ? 12 : 8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: _googleColors[index].withOpacity(opacity),
            boxShadow: expanded
                ? [
                    BoxShadow(
                      color: _googleColors[index].withOpacity(0.6),
                      blurRadius: 8,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
        );
      }),
    );
  }

  Widget _buildDebugPanel() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF1E1E1E),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white.withOpacity(0.1)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Debug Simulator (Keys: 1-4 Voice, 5-7 Pages, 8 Setup, F Froggy, M Media, D)',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.7),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              GestureDetector(
                onTap: () => setState(() => _showDebugPanel = false),
                child: Icon(
                  Icons.close,
                  size: 14,
                  color: Colors.white.withOpacity(0.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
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
                'Spotify Car Thing (7)',
                () => _openSpotifyActivity(),
              ),
              _debugBtn(
                'Setup Wizard (8)',
                () => setState(() => _showSetupWizard = !_showSetupWizard),
              ),
              _debugBtn(
                'Toggle Froggy (F)',
                () => setState(() => _enableFroggy = !_enableFroggy),
              ),
              _debugBtn(
                'Toggle Music (M)',
                () => widget.daemonService.togglePlayback(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _debugBtn(String label, VoidCallback onPressed) {
    return InkWell(
      onTap: onPressed,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.06),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: Colors.white.withOpacity(0.1)),
        ),
        child: Text(
          label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 11,
            fontWeight: FontWeight.w400,
          ),
        ),
      ),
    );
  }

  void _simulate(AssistantState state, {String? query, String? response}) {
    widget.daemonService.simulateState(state, query: query, response: response);
  }
}
