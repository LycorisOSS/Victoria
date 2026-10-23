//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import 'glowing_border.dart';
import 'media_card.dart';
import 'smarthome_grid.dart';

class AssistantScreen extends StatefulWidget {
  final DaemonService daemonService;

  const AssistantScreen({
    super.key,
    required this.daemonService,
  });

  @override
  State<AssistantScreen> createState() => _AssistantScreenState();
}

class _AssistantScreenState extends State<AssistantScreen> {
  AssistantState _state = AssistantState.idle;
  String? _query;
  String? _response;
  bool _showDebugPanel = false;

  late PageController _pageController;
  int _currentPage = 0;
  StreamSubscription<AssistantEvent>? _eventsSubscription;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _eventsSubscription = widget.daemonService.events.listen((event) {
      if (mounted) {
        setState(() {
          _state = event.state;
          _query = event.query;
          _response = event.response;
        });

        // Automatically return to assistant screen when active voice conversation occurs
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
      }
    });
  }

  @override
  void dispose() {
    _eventsSubscription?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOutCubic,
      );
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
            _goToPage(2);
          } else if (event.logicalKey == LogicalKeyboardKey.keyM) {
            widget.daemonService.simulateMediaToggle();
          } else if (event.logicalKey == LogicalKeyboardKey.keyD) {
            setState(() => _showDebugPanel = !_showDebugPanel);
          }
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black, // Pure black for OLED
        body: Stack(
          children: [
            // Glowing RGBY Border Frame
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(12.0),
                child: GlowingAssistantBorder(
                  state: _state,
                  cornerRadius: 36.0,
                  child: PageView(
                    controller: _pageController,
                    onPageChanged: (page) =>
                        setState(() => _currentPage = page),
                    children: [
                      // Page 0: Voice Assistant Core
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.all(32.0),
                          child: _buildCenterContent(),
                        ),
                      ),
                      // Page 1: Smart Home Dashboard
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 52, 16, 32),
                        child: SmartHomeGridWidget(
                          daemonService: widget.daemonService,
                        ),
                      ),
                      // Page 2: Spotify Now Playing
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 52, 16, 32),
                        child: MediaCardWidget(
                          daemonService: widget.daemonService,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // Top Status Bar (Connection badge & Tab navigation)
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
                              ? const Color(0xFF34A853) // Green
                              : const Color(0xFFFBBC05), // Yellow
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
                  Row(
                    children: [
                      _pageDot(0, Icons.mic),
                      const SizedBox(width: 8),
                      _pageDot(1, Icons.home_outlined),
                      const SizedBox(width: 8),
                      _pageDot(2, Icons.music_note_outlined),
                    ],
                  ),
                  IconButton(
                    icon: Icon(
                      Icons.tune,
                      size: 18,
                      color: Colors.white.withOpacity(0.3),
                    ),
                    onPressed: () {
                      setState(() => _showDebugPanel = !_showDebugPanel);
                    },
                    tooltip: 'Toggle Debug Panel (Key: D)',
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
          color: isSelected ? const Color(0xFF4285F4) : Colors.white.withOpacity(0.3),
        ),
      ),
    );
  }

  Widget _buildCenterContent() {
    switch (_state) {
      case AssistantState.idle:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildGoogleDots(opacity: 0.5),
            const SizedBox(height: 24),
            Text(
              'Daqiao Assistant',
              style: TextStyle(
                color: Colors.white.withOpacity(0.5),
                fontSize: 16,
                fontWeight: FontWeight.w300,
                letterSpacing: 1.0,
              ),
            ),
          ],
        );

      case AssistantState.listening:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildGoogleDots(opacity: 1.0, expanded: true),
            const SizedBox(height: 28),
            const Text(
              'Listening...',
              style: TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.w400,
                letterSpacing: 0.5,
              ),
            ),
          ],
        );

      case AssistantState.thinking:
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_query != null) ...[
              Text(
                '"$_query"',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.7),
                  fontSize: 16,
                  fontStyle: FontStyle.italic,
                ),
              ),
              const SizedBox(height: 20),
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
              Text(
                _query!,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.5),
                  fontSize: 14,
                ),
              ),
              const SizedBox(height: 12),
            ],
            Text(
              _response ?? '',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 22,
                fontWeight: FontWeight.w400,
                height: 1.3,
              ),
            ),
          ],
        );
    }
  }

  Widget _buildGoogleDots({double opacity = 1.0, bool expanded = false}) {
    final colors = const [
      Color(0xFF4285F4),
      Color(0xFFEA4335),
      Color(0xFFFBBC05),
      Color(0xFF34A853),
    ];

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
            color: colors[index].withOpacity(opacity),
            boxShadow: expanded
                ? [
                    BoxShadow(
                      color: colors[index].withOpacity(0.6),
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
                'Debug Simulator (Keys: 1-4 Voice, 5-7 Pages, M Media, D)',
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
                  query: 'Bật đèn phòng khách',
                ),
              ),
              _debugBtn(
                'Speaking (4)',
                () => _simulate(
                  AssistantState.speaking,
                  query: 'Bật đèn phòng khách',
                  response: 'Đã bật Living Room Light.',
                ),
              ),
              _debugBtn('Assistant (5)', () => _goToPage(0)),
              _debugBtn('Smart Home (6)', () => _goToPage(1)),
              _debugBtn('Spotify (7)', () => _goToPage(2)),
              _debugBtn(
                'Toggle Music (M)',
                () => widget.daemonService.simulateMediaToggle(),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _debugBtn(String label, VoidCallback onPressed) {
    return ElevatedButton(
      style: ElevatedButton.styleFrom(
        backgroundColor: const Color(0xFF2C2C2C),
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 11),
      ),
      onPressed: onPressed,
      child: Text(label),
    );
  }

  void _simulate(AssistantState state, {String? query, String? response}) {
    widget.daemonService.simulateState(state, query: query, response: response);
  }
}
