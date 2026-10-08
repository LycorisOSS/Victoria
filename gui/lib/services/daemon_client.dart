//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/assistant_state.dart';

class DaemonService {
  final String host;
  final int port;

  Socket? _socket;
  bool _isConnected = false;
  bool _disposed = false;

  final _eventController = StreamController<AssistantEvent>.broadcast();
  Stream<AssistantEvent> get events => _eventController.stream;
  bool get isConnected => _isConnected;

  String? lastQuery;
  String? lastResponse;
  AssistantState currentState = AssistantState.idle;

  Timer? _reconnectTimer;
  Timer? _speechTimeoutTimer;

  DaemonService({
    this.host = '127.0.0.1',
    this.port = 48123,
  });

  void start() {
    _connect();
  }

  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _speechTimeoutTimer?.cancel();
    _socket?.destroy();
    _eventController.close();
  }

  void _connect() async {
    if (_disposed) return;

    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 2),
      );
      _socket = socket;
      _isConnected = true;

      // Register client with daemon
      final hello = jsonEncode({
        'type': 'client_hello',
        'client': 'daqiao-flutter-gui',
      });
      socket.writeln(hello);

      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            _onMessage,
            onDone: _onDisconnected,
            onError: (_) => _onDisconnected(),
            cancelOnError: true,
          );
    } catch (_) {
      _onDisconnected();
    }
  }

  void _onDisconnected() {
    _isConnected = false;
    _socket?.destroy();
    _socket = null;

    if (!_disposed && (_reconnectTimer == null || !_reconnectTimer!.isActive)) {
      _reconnectTimer = Timer(const Duration(seconds: 2), _connect);
    }
  }

  void _onMessage(String line) {
    if (line.trim().isEmpty) return;

    try {
      final json = jsonDecode(line) as Map<String, dynamic>;
      final type = json['type'] as String?;

      switch (type) {
        case 'trigger_detected':
          _updateState(AssistantState.listening);
          break;

        case 'text_query':
        case 'utterance_transcribed':
          lastQuery = json['text'] as String?;
          _updateState(AssistantState.thinking, query: lastQuery);
          break;

        case 'assistant_response':
          lastQuery = json['query'] as String?;
          lastResponse = json['response'] as String?;
          _updateState(
            AssistantState.speaking,
            query: lastQuery,
            response: lastResponse,
          );

          // Return to idle after simulated speech display duration
          _speechTimeoutTimer?.cancel();
          final durationMs = ((lastResponse?.length ?? 20) * 80).clamp(3000, 10000);
          _speechTimeoutTimer = Timer(Duration(milliseconds: durationMs), () {
            _updateState(AssistantState.idle);
          });
          break;

        case 'playback_done':
          _updateState(AssistantState.idle);
          break;
      }
    } catch (_) {
      // Discard malformed IPC frames
    }
  }

  void _updateState(AssistantState state, {String? query, String? response}) {
    currentState = state;
    _eventController.add(AssistantEvent(
      state: state,
      query: query ?? lastQuery,
      response: response ?? lastResponse,
    ));
  }

  void simulateState(AssistantState state, {String? query, String? response}) {
    _speechTimeoutTimer?.cancel();
    if (query != null) lastQuery = query;
    if (response != null) lastResponse = response;
    _updateState(state, query: query, response: response);

    if (state == AssistantState.speaking) {
      _speechTimeoutTimer = Timer(const Duration(seconds: 4), () {
        _updateState(AssistantState.idle);
      });
    }
  }
}
