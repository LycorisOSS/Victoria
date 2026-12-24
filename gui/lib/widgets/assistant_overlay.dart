//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import '../theme.dart';
import 'virtual_keyboard.dart';
import 'weather_forecast_card.dart';

class _ChatMessage {
  final bool isUser;
  final String text;
  final Map<String, dynamic>? card;

  const _ChatMessage({required this.isUser, required this.text, this.card});
}

class AssistantOverlayHost extends StatefulWidget {
  final DaemonService daemonService;
  final Widget child;

  const AssistantOverlayHost({
    super.key,
    required this.daemonService,
    required this.child,
  });

  @override
  State<AssistantOverlayHost> createState() => _AssistantOverlayHostState();
}

class _AssistantOverlayHostState extends State<AssistantOverlayHost> {
  AssistantState _state = AssistantState.idle;
  String? _query;
  String? _response;
  Map<String, dynamic>? _card;
  bool _expanded = false;
  bool _userCollapsedThisSession = false;
  bool _showKeyboard = false;
  final List<_ChatMessage> _messages = [];
  final TextEditingController _textController = TextEditingController();
  final FocusNode _inputFocusNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  StreamSubscription<AssistantEvent>? _eventSub;

  @override
  void initState() {
    super.initState();
    _state = widget.daemonService.currentState;
    _query = widget.daemonService.lastQuery;
    _response = widget.daemonService.lastResponse;
    _card = widget.daemonService.lastCard;
    if (_query != null && _query!.trim().isNotEmpty) {
      _messages.add(_ChatMessage(isUser: true, text: _query!.trim()));
    }
    if (_response != null && _response!.trim().isNotEmpty) {
      _messages.add(
        _ChatMessage(isUser: false, text: _response!.trim(), card: _card),
      );
    }
    _eventSub = widget.daemonService.events.listen(_onAssistantEvent);
  }

  void _onAssistantEvent(AssistantEvent event) {
    if (!mounted) return;
    setState(() {
      _state = event.state;
      _query = event.query;
      _response = event.response;
      if (event.state == AssistantState.speaking) {
        _card = event.card;
      } else if (event.state == AssistantState.listening ||
          event.state == AssistantState.thinking ||
          event.state == AssistantState.idle) {
        _card = null;
      }

      if (event.state == AssistantState.thinking &&
          event.query != null &&
          event.query!.trim().isNotEmpty) {
        final q = event.query!.trim();
        if (_messages.isEmpty ||
            !_messages.last.isUser ||
            _messages.last.text != q) {
          _messages.add(_ChatMessage(isUser: true, text: q));
        }
      } else if (event.state == AssistantState.speaking &&
          event.response != null &&
          event.response!.trim().isNotEmpty) {
        final q = event.query?.trim();
        if (q != null &&
            q.isNotEmpty &&
            (_messages.isEmpty ||
                !_messages.last.isUser ||
                _messages.last.text != q)) {
          // Ensure the user's question precedes the reply when a fast hook
          // skips straight to speaking.
          final alreadyLastUser =
              _messages.length >= 2 &&
              _messages[_messages.length - 2].isUser &&
              _messages[_messages.length - 2].text == q;
          if (!alreadyLastUser) {
            _messages.add(_ChatMessage(isUser: true, text: q));
          }
        }
        final r = event.response!.trim();
        if (_messages.isEmpty ||
            _messages.last.isUser ||
            _messages.last.text != r) {
          _messages.add(_ChatMessage(isUser: false, text: r, card: event.card));
        }
      } else if (event.state == AssistantState.idle && !_expanded) {
        _userCollapsedThisSession = false;
      }
    });
    if (_expanded) {
      _scrollToBottom();
    }
  }

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    });
  }

  void _submitText() {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    _textController.clear();
    setState(() {
      if (_messages.isEmpty ||
          !_messages.last.isUser ||
          _messages.last.text != text) {
        _messages.add(_ChatMessage(isUser: true, text: text));
      }
    });
    widget.daemonService.sendTextQuery(text);
    _scrollToBottom();
  }

  void _collapseOverlay() {
    VirtualKeyboardHost.maybeOf(context)?.hide();
    setState(() {
      _expanded = false;
      _showKeyboard = false;
      _userCollapsedThisSession = true;
    });
  }

  void _clearChat() {
    setState(() {
      _messages.clear();
      _query = null;
      _response = null;
      _card = null;
    });
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _textController.dispose();
    _inputFocusNode.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showTopBar = !_expanded && _state != AssistantState.idle;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) {
                  return FadeTransition(
                    opacity: animation,
                    child: SlideTransition(
                      position: Tween<Offset>(
                        begin: const Offset(0, -0.22),
                        end: Offset.zero,
                      ).animate(animation),
                      child: child,
                    ),
                  );
                },
                child: showTopBar
                    ? KeyedSubtree(
                        key: const ValueKey('top_bar'),
                        child: _buildTopOverlayBar(context),
                      )
                    : const SizedBox.shrink(key: ValueKey('top_bar_hidden')),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: IgnorePointer(
            ignoring: !_expanded,
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 260),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                return FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.06),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                );
              },
              child: _expanded
                  ? KeyedSubtree(
                      key: const ValueKey('expanded_chat'),
                      child: _buildExpandedChat(context),
                    )
                  : const SizedBox.shrink(key: ValueKey('expanded_hidden')),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildTopOverlayBar(BuildContext context) {
    final theme = Theme.of(context);
    final isVi = widget.daemonService.language == 'vi-VN';

    final String primaryText;
    final String? secondaryText;
    switch (_state) {
      case AssistantState.listening:
        final live = _query?.trim();
        primaryText = (live != null && live.isNotEmpty)
            ? live
            : (isVi ? 'Đang lắng nghe...' : 'Listening...');
        secondaryText = null;
        break;
      case AssistantState.thinking:
        primaryText = (_query != null && _query!.trim().isNotEmpty)
            ? _query!.trim()
            : (isVi ? 'Đang xử lý...' : 'Thinking...');
        secondaryText = isVi ? 'Đang xử lý...' : 'Thinking...';
        break;
      case AssistantState.speaking:
        primaryText = (_response != null && _response!.trim().isNotEmpty)
            ? _response!.trim()
            : (isVi ? 'Đang trả lời...' : 'Speaking...');
        secondaryText = (_query != null && _query!.trim().isNotEmpty)
            ? _query!.trim()
            : null;
        break;
      case AssistantState.idle:
        primaryText = '';
        secondaryText = null;
        break;
    }

    return RepaintBoundary(
      child: GestureDetector(
        onTap: () {
          setState(() => _expanded = true);
          _scrollToBottom();
        },
        onVerticalDragEnd: (details) {
          if ((details.primaryVelocity ?? 0) > 60) {
            setState(() => _expanded = true);
            _scrollToBottom();
          }
        },
        child: Material(
          color: const Color(0xF214171E),
          elevation: 6,
          shadowColor: Colors.black54,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
            side: const BorderSide(color: Color(0xFF2B313E), width: 1),
          ),
          clipBehavior: Clip.antiAlias,
          child: AnimatedSize(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Thin 4-color Google Assistant accent strip along top edge.
                const SizedBox(
                  height: 3,
                  child: Row(
                    children: [
                      Expanded(
                        child: ColoredBox(color: VictoriaTheme.googleBlue),
                      ),
                      Expanded(
                        child: ColoredBox(color: VictoriaTheme.googleRed),
                      ),
                      Expanded(
                        child: ColoredBox(color: VictoriaTheme.googleYellow),
                      ),
                      Expanded(
                        child: ColoredBox(color: VictoriaTheme.googleGreen),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
                  child: Row(
                    children: [
                      _buildStateBadge(),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (secondaryText != null)
                              Text(
                                secondaryText,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: const Color(0xFF9BA4B5),
                                ),
                              ),
                            Text(
                              primaryText,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall?.copyWith(
                                color: const Color(0xFFF2F4F8),
                                fontWeight: FontWeight.w500,
                                height: 1.3,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: isVi ? 'Mở trò chuyện' : 'Expand chat',
                        icon: const Icon(
                          Icons.open_in_full_rounded,
                          size: 19,
                          color: Color(0xFFB6C0D2),
                        ),
                        onPressed: () {
                          setState(() => _expanded = true);
                          _scrollToBottom();
                        },
                      ),
                      if (_state == AssistantState.listening)
                        IconButton(
                          tooltip: isVi ? 'Hủy' : 'Cancel',
                          icon: const Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: Color(0xFFB6C0D2),
                          ),
                          onPressed: widget.daemonService.cancelListening,
                        )
                      else if (_state == AssistantState.speaking)
                        IconButton(
                          tooltip: isVi ? 'Dừng' : 'Stop',
                          icon: const Icon(
                            Icons.stop_rounded,
                            size: 20,
                            color: Color(0xFFEA4335),
                          ),
                          onPressed: widget.daemonService.stopAudio,
                        ),
                    ],
                  ),
                ),
                if (_state == AssistantState.speaking &&
                    _card != null &&
                    _card!['type'] == 'weather')
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                    child: WeatherForecastCard(card: _card!, compact: true),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStateBadge() {
    switch (_state) {
      case AssistantState.listening:
        return const _GoogleDotsPulse();
      case AssistantState.thinking:
        return const SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            color: VictoriaTheme.googleBlue,
          ),
        );
      case AssistantState.speaking:
        return Container(
          width: 28,
          height: 28,
          decoration: BoxDecoration(
            color: VictoriaTheme.googleBlue.withValues(alpha: 0.18),
            shape: BoxShape.circle,
          ),
          child: const Icon(
            Icons.graphic_eq_rounded,
            size: 18,
            color: VictoriaTheme.googleBlue,
          ),
        );
      case AssistantState.idle:
        return const SizedBox(width: 24, height: 24);
    }
  }

  Widget _buildExpandedChat(BuildContext context) {
    final theme = Theme.of(context);
    final isVi = widget.daemonService.language == 'vi-VN';
    final isListening = _state == AssistantState.listening;
    final isSpeaking = _state == AssistantState.speaking;
    final isThinking = _state == AssistantState.thinking;
    final globalKeyboard = VirtualKeyboardHost.maybeOf(context);
    final keyboardShown = globalKeyboard != null
        ? globalKeyboard.isVisible
        : _showKeyboard;

    return Material(
      color: const Color(0xFF0F1115),
      child: SafeArea(
        child: Column(
          children: [
            // ChatGPT-style dark top header
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: const BoxDecoration(
                color: Color(0xFF14171D),
                border: Border(
                  bottom: BorderSide(color: Color(0xFF232732), width: 1),
                ),
              ),
              child: Row(
                children: [
                  const _VictoriaAvatar(size: 26),
                  const SizedBox(width: 10),
                  Text(
                    'Victoria',
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: const Color(0xFFF2F4F8),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (_state != AssistantState.idle) ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF232836),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        isListening
                            ? (isVi ? 'Đang nghe' : 'Listening')
                            : isThinking
                            ? (isVi ? 'Đang nghĩ' : 'Thinking')
                            : (isVi ? 'Đang nói' : 'Speaking'),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: VictoriaTheme.googleBlue,
                        ),
                      ),
                    ),
                  ],
                  const Spacer(),
                  if (_messages.isNotEmpty)
                    IconButton(
                      tooltip: isVi ? 'Cuộc trò chuyện mới' : 'New chat',
                      icon: const Icon(
                        Icons.add_comment_outlined,
                        size: 20,
                        color: Color(0xFFB6C0D2),
                      ),
                      onPressed: _clearChat,
                    ),
                  IconButton(
                    tooltip: isVi ? 'Thu gọn' : 'Close',
                    icon: const Icon(
                      Icons.close_rounded,
                      size: 22,
                      color: Color(0xFFB6C0D2),
                    ),
                    onPressed: _collapseOverlay,
                  ),
                ],
              ),
            ),

            // Message thread
            Expanded(
              child: _messages.isEmpty && !isListening && !isThinking
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const _VictoriaAvatar(size: 42),
                          const SizedBox(height: 12),
                          Text(
                            isVi
                                ? 'Tôi có thể giúp gì cho bạn?'
                                : 'How can I help you?',
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: const Color(0xFFDCE2EE),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      itemCount:
                          _messages.length +
                          (isListening || isThinking ? 1 : 0),
                      itemBuilder: (context, index) {
                        if (index >= _messages.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                _buildStateBadge(),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    isListening
                                        ? ((_query != null &&
                                                  _query!.trim().isNotEmpty)
                                              ? _query!.trim()
                                              : (isVi
                                                    ? 'Đang lắng nghe...'
                                                    : 'Listening...'))
                                        : (isVi
                                              ? 'Đang suy nghĩ...'
                                              : 'Thinking...'),
                                    style: theme.textTheme.bodyMedium?.copyWith(
                                      color: const Color(0xFFAEB7C8),
                                      fontStyle: FontStyle.italic,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        final msg = _messages[index];
                        Widget bubble;
                        if (msg.isUser) {
                          bubble = Align(
                            alignment: Alignment.centerRight,
                            child: Container(
                              margin: const EdgeInsets.only(bottom: 12),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              constraints: const BoxConstraints(maxWidth: 520),
                              decoration: BoxDecoration(
                                color: const Color(0xFF262B36),
                                borderRadius: BorderRadius.circular(18),
                              ),
                              child: Text(
                                msg.text,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  color: const Color(0xFFF2F4F8),
                                  height: 1.4,
                                ),
                              ),
                            ),
                          );
                        } else {
                          bubble = Padding(
                            padding: const EdgeInsets.only(bottom: 14),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Padding(
                                  padding: EdgeInsets.only(top: 2),
                                  child: _VictoriaAvatar(size: 24),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        msg.text,
                                        style: theme.textTheme.bodyMedium
                                            ?.copyWith(
                                              color: const Color(0xFFE6EAF2),
                                              height: 1.45,
                                            ),
                                      ),
                                      if (msg.card != null &&
                                          msg.card!['type'] == 'weather') ...[
                                        const SizedBox(height: 10),
                                        ConstrainedBox(
                                          constraints: const BoxConstraints(
                                            maxWidth: 560,
                                          ),
                                          child: WeatherForecastCard(
                                            card: msg.card!,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        }
                        return TweenAnimationBuilder<double>(
                          key: ValueKey('msg_${index}_${msg.isUser}'),
                          tween: Tween(begin: 0.0, end: 1.0),
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          builder: (context, t, child) {
                            return Opacity(
                              opacity: t,
                              child: Transform.translate(
                                offset: Offset(0, (1.0 - t) * 10),
                                child: child,
                              ),
                            );
                          },
                          child: bubble,
                        );
                      },
                    ),
            ),

            // ChatGPT-style bottom composer bar
            Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              decoration: const BoxDecoration(
                color: Color(0xFF14171D),
                border: Border(
                  top: BorderSide(color: Color(0xFF232732), width: 1),
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFF1E222B),
                        borderRadius: BorderRadius.circular(24),
                        border: Border.all(color: const Color(0xFF2E3442)),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      child: TextField(
                        controller: _textController,
                        focusNode: _inputFocusNode,
                        textInputAction: TextInputAction.send,
                        readOnly: globalKeyboard == null && _showKeyboard,
                        showCursor: true,
                        onTap: () {
                          if (globalKeyboard == null && !_showKeyboard) {
                            setState(() => _showKeyboard = true);
                          }
                        },
                        onSubmitted: (_) => _submitText(),
                        style: const TextStyle(
                          color: Color(0xFFF2F4F8),
                          fontSize: 15,
                        ),
                        decoration: InputDecoration(
                          border: InputBorder.none,
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            vertical: 11,
                          ),
                          hintText: isVi
                              ? 'Hỏi Victoria...'
                              : 'Message Victoria',
                          hintStyle: const TextStyle(color: Color(0xFF838C9E)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton(
                    tooltip: keyboardShown ? 'Hide keyboard' : 'Show keyboard',
                    icon: Icon(
                      keyboardShown
                          ? Icons.keyboard_hide_rounded
                          : Icons.keyboard_alt_outlined,
                      color: const Color(0xFFB6C0D2),
                    ),
                    onPressed: () {
                      if (globalKeyboard != null) {
                        globalKeyboard.toggleFor(_inputFocusNode);
                      } else {
                        setState(() => _showKeyboard = !_showKeyboard);
                      }
                    },
                  ),
                  IconButton(
                    tooltip: isListening
                        ? (isVi ? 'Hủy' : 'Cancel')
                        : isSpeaking
                        ? (isVi ? 'Dừng' : 'Stop')
                        : (isVi ? 'Nói' : 'Voice'),
                    icon: Icon(
                      isListening || isSpeaking
                          ? Icons.stop_rounded
                          : Icons.mic_rounded,
                      color: isListening || isSpeaking
                          ? VictoriaTheme.googleRed
                          : const Color(0xFFB6C0D2),
                    ),
                    onPressed: () {
                      if (isListening) {
                        widget.daemonService.cancelListening();
                      } else if (isSpeaking) {
                        widget.daemonService.stopAudio();
                      } else {
                        widget.daemonService.startListening();
                      }
                    },
                  ),
                  IconButton.filled(
                    tooltip: isVi ? 'Gửi' : 'Send',
                    style: IconButton.styleFrom(
                      backgroundColor: VictoriaTheme.googleBlue,
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.arrow_upward_rounded, size: 20),
                    onPressed: _submitText,
                  ),
                ],
              ),
            ),

            AnimatedSwitcher(
              duration: const Duration(milliseconds: 180),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeInCubic,
              transitionBuilder: (child, animation) {
                return SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0, 0.25),
                    end: Offset.zero,
                  ).animate(animation),
                  child: FadeTransition(opacity: animation, child: child),
                );
              },
              child: globalKeyboard == null && _showKeyboard
                  ? KeyedSubtree(
                      key: const ValueKey('local_keyboard'),
                      child: VirtualKeyboard(
                        controller: _textController,
                        onSubmit: _submitText,
                        onHide: () => setState(() => _showKeyboard = false),
                      ),
                    )
                  : const SizedBox.shrink(key: ValueKey('local_keyboard_off')),
            ),
          ],
        ),
      ),
    );
  }
}

class _VictoriaAvatar extends StatelessWidget {
  final double size;

  const _VictoriaAvatar({required this.size});

  @override
  Widget build(BuildContext context) {
    final dot = size * 0.28;
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        color: Color(0xFF1F2430),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Wrap(
          spacing: 2,
          runSpacing: 2,
          children: [
            _dot(dot, VictoriaTheme.googleBlue),
            _dot(dot, VictoriaTheme.googleRed),
            _dot(dot, VictoriaTheme.googleYellow),
            _dot(dot, VictoriaTheme.googleGreen),
          ],
        ),
      ),
    );
  }

  Widget _dot(double d, Color color) => Container(
    width: d,
    height: d,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

class _GoogleDotsPulse extends StatefulWidget {
  const _GoogleDotsPulse();

  @override
  State<_GoogleDotsPulse> createState() => _GoogleDotsPulseState();
}

class _GoogleDotsPulseState extends State<_GoogleDotsPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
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
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          const colors = VictoriaTheme.googleColors;
          return SizedBox(
            width: 36,
            height: 24,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (var i = 0; i < colors.length; i++)
                  Transform.translate(
                    offset: Offset(
                      0,
                      math.sin(_controller.value * 2 * math.pi + i * 0.9) * 4.0,
                    ),
                    child: Container(
                      width: 6.5,
                      height: 6.5,
                      decoration: BoxDecoration(
                        color: colors[i],
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}
