//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class SoloistState {
  final bool isConnected;
  final bool loggedIn;
  final bool isActive;
  final String deviceName;
  final String status;
  final int? volume;
  final int? positionMs;
  final int? durationMs;
  final String? trackUri;
  final String? trackName;

  const SoloistState({
    this.isConnected = false,
    this.loggedIn = false,
    this.isActive = false,
    this.deviceName = 'Daqiao Speaker',
    this.status = 'idle',
    this.volume,
    this.positionMs,
    this.durationMs,
    this.trackUri,
    this.trackName,
  });

  bool get isPlaying => status == 'playing';
  bool get canControl => isConnected && loggedIn;

  SoloistState copyWith({
    bool? isConnected,
    bool? loggedIn,
    bool? isActive,
    String? deviceName,
    String? status,
    int? volume,
    int? positionMs,
    int? durationMs,
    String? trackUri,
    String? trackName,
  }) {
    return SoloistState(
      isConnected: isConnected ?? this.isConnected,
      loggedIn: loggedIn ?? this.loggedIn,
      isActive: isActive ?? this.isActive,
      deviceName: deviceName ?? this.deviceName,
      status: status ?? this.status,
      volume: volume ?? this.volume,
      positionMs: positionMs ?? this.positionMs,
      durationMs: durationMs ?? this.durationMs,
      trackUri: trackUri ?? this.trackUri,
      trackName: trackName ?? this.trackName,
    );
  }
}

class SoloistClient {
  static const String defaultWsUrl = 'ws://127.0.0.1:9455';
  static const Duration _reconnectDelay = Duration(seconds: 3);

  final String wsUrl;
  final StreamController<SoloistState> _stateController =
      StreamController<SoloistState>.broadcast();

  WebSocket? _socket;
  Timer? _reconnectTimer;
  bool _disposed = false;
  bool _connecting = false;
  SoloistState _state = const SoloistState();

  SoloistClient({this.wsUrl = defaultWsUrl});

  SoloistState get currentState => _state;
  Stream<SoloistState> get stateEvents => _stateController.stream;

  bool get isConnected => _state.isConnected;
  bool get loggedIn => _state.loggedIn;
  bool get isActive => _state.isActive;
  bool get canControl => _state.isConnected && _state.loggedIn;
  String get deviceName => _state.deviceName;

  Future<void> connect() async {
    if (_disposed || _connecting || _socket != null) return;
    _connecting = true;
    try {
      final ws = await WebSocket.connect(wsUrl);
      if (_disposed) {
        await ws.close();
        return;
      }
      _socket = ws;
      _updateState(_state.copyWith(isConnected: true));
      ws.listen(
        _handleMessage,
        onDone: _handleDisconnect,
        onError: (_) => _handleDisconnect(),
        cancelOnError: true,
      );
      _send({'type': 'command', 'command': 'get_auth_state'});
      _send({'type': 'command', 'command': 'get_state'});
    } catch (_) {
      if (!_disposed) {
        _scheduleReconnect();
      }
    } finally {
      _connecting = false;
    }
  }

  void _handleDisconnect() {
    _socket = null;
    if (_disposed) return;
    _updateState(_state.copyWith(isConnected: false));
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(_reconnectDelay, () {
      if (!_disposed) {
        connect();
      }
    });
  }

  void _updateState(SoloistState next) {
    _state = next;
    if (!_stateController.isClosed) {
      _stateController.add(next);
    }
  }

  void _handleMessage(dynamic raw) {
    if (raw is! String) return;
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return;
      final type = data['type'] as String?;
      switch (type) {
        case 'auth_state':
          _updateState(_state.copyWith(
            isConnected: true,
            loggedIn: data['logged_in'] == true,
            isActive: data['is_active'] == true,
            deviceName: data['device_name'] as String?,
          ));
          break;
        case 'device_changed':
          _updateState(_state.copyWith(
            isActive: data['is_active'] == true,
            deviceName: data['device_name'] as String?,
          ));
          break;
        case 'playback_changed':
          _updateState(_state.copyWith(
            status: data['status'] as String?,
          ));
          break;
        case 'volume_changed':
          final vol = data['volume'];
          if (vol is num) {
            _updateState(_state.copyWith(volume: vol.round()));
          }
          break;
        case 'position_sync':
          final pos = data['position_ms'];
          if (pos is num) {
            _updateState(_state.copyWith(positionMs: pos.round()));
          }
          break;
        case 'track_changed':
          final item = data['item'];
          if (item is Map<String, dynamic>) {
            _applyItem(item);
          }
          break;
        case 'playback_state':
          final item = data['item'];
          String? trackUri = _state.trackUri;
          String? trackName = _state.trackName;
          int? durationMs = _state.durationMs;
          if (item is Map<String, dynamic>) {
            trackUri = item['uri'] as String? ?? trackUri;
            final dec = item['decorations'];
            if (dec is Map<String, dynamic>) {
              final id = dec['identity'];
              if (id is Map<String, dynamic>) {
                trackName = id['name'] as String? ?? trackName;
              }
              final pb = dec['playback'];
              if (pb is Map<String, dynamic> && pb['duration_ms'] is num) {
                durationMs = (pb['duration_ms'] as num).round();
              }
            }
          }
          final pos = data['position'];
          int? positionMs = _state.positionMs;
          if (pos is Map<String, dynamic> && pos['position_ms'] is num) {
            positionMs = (pos['position_ms'] as num).round();
          }
          final vol = data['volume'];
          _updateState(_state.copyWith(
            isConnected: true,
            loggedIn: true,
            status: data['status'] as String?,
            isActive: data['is_active'] as bool?,
            volume: vol is num ? vol.round() : null,
            positionMs: positionMs,
            durationMs: durationMs,
            trackUri: trackUri,
            trackName: trackName,
          ));
          break;
      }
    } catch (_) {}
  }

  void _applyItem(Map<String, dynamic> item) {
    final trackUri = item['uri'] as String?;
    String? trackName;
    int? durationMs;
    final dec = item['decorations'];
    if (dec is Map<String, dynamic>) {
      final id = dec['identity'];
      if (id is Map<String, dynamic>) {
        trackName = id['name'] as String?;
      }
      final pb = dec['playback'];
      if (pb is Map<String, dynamic> && pb['duration_ms'] is num) {
        durationMs = (pb['duration_ms'] as num).round();
      }
    }
    _updateState(_state.copyWith(
      trackUri: trackUri,
      trackName: trackName,
      durationMs: durationMs,
    ));
  }

  bool _send(Map<String, dynamic> payload) {
    final ws = _socket;
    if (ws == null) return false;
    try {
      ws.add(jsonEncode(payload));
      return true;
    } catch (_) {
      return false;
    }
  }

  bool play({String? uri}) {
    if (!canControl) return false;
    if (!_state.isActive) {
      _send({'type': 'command', 'command': 'activate'});
    }
    final payload = <String, dynamic>{
      'type': 'command',
      'command': 'play',
    };
    if (uri != null && uri.isNotEmpty) {
      payload['uri'] = uri;
    }
    return _send(payload);
  }

  bool pause() {
    if (!canControl) return false;
    return _send({'type': 'command', 'command': 'pause'});
  }

  bool skipNext() {
    if (!canControl) return false;
    return _send({'type': 'command', 'command': 'skip_next'});
  }

  bool skipPrevious() {
    if (!canControl) return false;
    return _send({'type': 'command', 'command': 'skip_prev'});
  }

  bool seek(int positionMs) {
    if (!canControl) return false;
    return _send({
      'type': 'command',
      'command': 'seek',
      'position_ms': positionMs < 0 ? 0 : positionMs,
    });
  }

  bool setVolume(int percent) {
    if (!canControl) return false;
    return _send({
      'type': 'command',
      'command': 'set_volume',
      'volume': percent.clamp(0, 100),
    });
  }

  bool addToQueue(String uri) {
    if (!canControl || uri.isEmpty) return false;
    return _send({'type': 'command', 'command': 'add_to_queue', 'uri': uri});
  }

  bool activate() {
    if (!canControl) return false;
    return _send({'type': 'command', 'command': 'activate'});
  }

  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _socket?.close();
    _socket = null;
    _stateController.close();
  }
}
