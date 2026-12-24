//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/assistant_state.dart';

class UsbStorageState {
  final bool mounted;
  final String device;
  final String mountPoint;
  final int docCount;
  final int audioCount;

  const UsbStorageState({
    this.mounted = false,
    this.device = '',
    this.mountPoint = '',
    this.docCount = 0,
    this.audioCount = 0,
  });

  factory UsbStorageState.fromJson(Map<String, dynamic> json) {
    return UsbStorageState(
      mounted: json['mounted'] as bool? ?? false,
      device: json['device'] as String? ?? '',
      mountPoint: json['mount_point'] as String? ?? '',
      docCount: (json['doc_count'] as num?)?.toInt() ?? 0,
      audioCount: (json['audio_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class DocumentSummary {
  final int id;
  final String title;
  final String sourcePath;
  final int pageCount;

  const DocumentSummary({
    required this.id,
    required this.title,
    this.sourcePath = '',
    this.pageCount = 0,
  });

  factory DocumentSummary.fromJson(Map<String, dynamic> json) {
    return DocumentSummary(
      id: (json['id'] as num?)?.toInt() ?? 0,
      title: json['title'] as String? ?? '',
      sourcePath: json['source_path'] as String? ?? '',
      pageCount: (json['page_count'] as num?)?.toInt() ?? 0,
    );
  }
}

class DocumentPage {
  final int page;
  final String text;

  const DocumentPage({required this.page, required this.text});

  factory DocumentPage.fromJson(Map<String, dynamic> json) {
    return DocumentPage(
      page: (json['page'] as num?)?.toInt() ?? 0,
      text: json['text'] as String? ?? '',
    );
  }
}

class DocumentContent {
  final int id;
  final String title;
  final String sourcePath;
  final List<DocumentPage> pages;

  const DocumentContent({
    required this.id,
    required this.title,
    this.sourcePath = '',
    this.pages = const [],
  });

  factory DocumentContent.fromJson(Map<String, dynamic> json) {
    final rawPages = json['pages'] as List<dynamic>? ?? const [];
    return DocumentContent(
      id: (json['id'] as num?)?.toInt() ?? 0,
      title: json['title'] as String? ?? '',
      sourcePath: json['source_path'] as String? ?? '',
      pages: rawPages
          .whereType<Map<String, dynamic>>()
          .map(DocumentPage.fromJson)
          .toList(),
    );
  }
}

class DaemonService {
  final String host;
  final int port;
  final String? authToken;

  Socket? _socket;
  bool _isConnected = false;
  bool _disposed = false;

  final ValueNotifier<bool> connection = ValueNotifier<bool>(false);

  final _eventController = StreamController<AssistantEvent>.broadcast();
  Stream<AssistantEvent> get events => _eventController.stream;

  final _navigateController = StreamController<String>.broadcast();
  Stream<String> get navigationEvents => _navigateController.stream;

  final _mediaController = StreamController<MediaState>.broadcast();
  Stream<MediaState> get mediaEvents => _mediaController.stream;

  final _deviceController =
      StreamController<List<SmartHomeDeviceState>>.broadcast();
  Stream<List<SmartHomeDeviceState>> get deviceEvents =>
      _deviceController.stream;

  final _languageController = StreamController<String>.broadcast();
  Stream<String> get languageEvents => _languageController.stream;

  final _audioLevelController = StreamController<AudioLevel>.broadcast();
  Stream<AudioLevel> get audioLevels => _audioLevelController.stream;

  final _timerController = StreamController<List<ActiveTimer>>.broadcast();
  Stream<List<ActiveTimer>> get timerEvents => _timerController.stream;

  final _configResponseController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get configResponses =>
      _configResponseController.stream;

  final _oauthPromptController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get oauthPrompts =>
      _oauthPromptController.stream;

  final _oauthSuccessController = StreamController<String>.broadcast();
  Stream<String> get oauthSuccesses => _oauthSuccessController.stream;

  final _setupPortalController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get setupPortalEvents =>
      _setupPortalController.stream;

  final _wakeEnrollController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get wakeEnrollEvents =>
      _wakeEnrollController.stream;

  final _usbStorageController = StreamController<UsbStorageState>.broadcast();
  Stream<UsbStorageState> get usbStorageEvents => _usbStorageController.stream;

  final _documentsController =
      StreamController<List<DocumentSummary>>.broadcast();
  Stream<List<DocumentSummary>> get documentsEvents =>
      _documentsController.stream;

  final _documentContentController =
      StreamController<DocumentContent>.broadcast();
  Stream<DocumentContent> get documentContentEvents =>
      _documentContentController.stream;

  final _downloadBinaryController =
      StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get downloadBinaryEvents =>
      _downloadBinaryController.stream;

  final _otaController = StreamController<OtaUpdateState>.broadcast();
  Stream<OtaUpdateState> get otaEvents => _otaController.stream;
  OtaUpdateState currentOta = const OtaUpdateState();

  bool get isConnected => _isConnected;

  String? lastQuery;
  String? lastResponse;
  Map<String, dynamic>? lastCard;
  AssistantState currentState = AssistantState.idle;
  MediaState currentMedia = const MediaState();
  UsbStorageState currentUsb = const UsbStorageState();
  List<DocumentSummary> documents = [];
  String? userName;
  String _language;
  String get language => _language;

  List<SmartHomeDeviceState> devices = [];
  List<ActiveTimer> timers = [];

  Timer? _reconnectTimer;
  Timer? _speechTimeoutTimer;
  Timer? _simEnrollTimer;
  int _simTimerSeq = 1;
  final bool simulate;

  DaemonService({
    this.host = '127.0.0.1',
    this.port = 48123,
    this.authToken,
    String initialLanguage = 'vi-VN',
    this.simulate = false,
  }) : _language = initialLanguage;

  void start() {
    if (simulate) {
      _startSimulation();
      return;
    }
    _connect();
  }

  void _startSimulation() {
    _isConnected = true;
    connection.value = true;
    devices = [
      const SmartHomeDeviceState(
        id: 'light.living_room',
        name: 'Living Room Light',
        deviceType: 'light',
        state: 'on',
        room: 'Living Room',
        attributes: {'brightness': 200},
      ),
      const SmartHomeDeviceState(
        id: 'climate.bedroom_ac',
        name: 'Bedroom AC',
        deviceType: 'climate',
        state: 'on',
        room: 'Bedroom',
        attributes: {'temperature': 24},
      ),
      const SmartHomeDeviceState(
        id: 'lock.front_door',
        name: 'Front Door',
        deviceType: 'lock',
        state: 'locked',
        room: 'Entry',
      ),
    ];
    currentMedia = MediaState(
      isConfigured: true,
      isPlaying: false,
      title: 'Midnight Rain (Lo-Fi)',
      artist: 'Victoria Radio',
      album: 'Pi 4B Sessions',
      durationMs: 210000,
      progressMs: 42000,
      volumePercent: 75,
      deviceName: 'Victoria',
      receivedAt: DateTime.now(),
    );
    _deviceController.add(List.from(devices));
    _mediaController.add(currentMedia);
  }

  void _send(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || !_isConnected) return;
    try {
      socket.writeln(jsonEncode(payload));
    } catch (_) {
      _onDisconnected();
    }
  }

  void setLanguage(String lang) {
    if (_language != lang) {
      _language = lang;
      _languageController.add(_language);
      _send({'type': 'config_update', 'language': lang});
    }
  }

  void sendConfigUpdate(Map<String, dynamic> fields) {
    if (simulate || fields.isEmpty) return;
    _send({'type': 'config_update', ...fields});
  }

  @visibleForTesting
  static Map<String, dynamic> buildConfigUpdatePayload({
    String? deviceName,
    String? userName,
    String? wakePhrase,
    String? language,
    String? llmProvider,
    String? geminiApiKey,
    String? geminiModel,
    String? googleClientId,
    String? googleClientSecret,
    String? openaiApiKey,
    String? openaiBaseUrl,
    String? openaiModel,
    String? groqApiKey,
    String? groqModel,
    String? ollamaEndpoint,
    String? ollamaModel,
    String? ollamaApiKey,
    String? smarthomeProvider,
    String? haUrl,
    String? haToken,
    String? spotifySoloistApiKey,
    String? spotifyClientId,
    String? spotifyClientSecret,
    String? spotifyRefreshToken,
    bool? webhostEnabled,
    int? webhostPort,
    bool? webhostSftpEnabled,
    bool? webhostDeveloperSshEnabled,
    String? webhostSshPublicKey,
    bool? nasEnabled,
    String? nasShareName,
    bool? nasReadOnly,
    bool? nasGuestOk,
    String? nasUsername,
    String? nasPassword,
    bool? kodiEnabled,
    String? audioPlaybackDevice,
  }) {
    return <String, dynamic>{
      'type': 'config_update',
      if (deviceName != null) 'device_name': deviceName,
      if (userName != null) 'user_name': userName,
      if (wakePhrase != null) 'wake_phrase': wakePhrase,
      if (language != null) 'language': language,
      if (llmProvider != null) 'llm_provider': llmProvider,
      if (geminiApiKey != null) 'gemini_api_key': geminiApiKey,
      if (geminiModel != null) 'gemini_model': geminiModel,
      if (googleClientId != null) 'google_client_id': googleClientId,
      if (googleClientSecret != null)
        'google_client_secret': googleClientSecret,
      if (openaiApiKey != null) 'openai_api_key': openaiApiKey,
      if (openaiBaseUrl != null) 'openai_base_url': openaiBaseUrl,
      if (openaiModel != null) 'openai_model': openaiModel,
      if (groqApiKey != null) 'groq_api_key': groqApiKey,
      if (groqModel != null) 'groq_model': groqModel,
      if (ollamaEndpoint != null) 'ollama_endpoint': ollamaEndpoint,
      if (ollamaModel != null) 'ollama_model': ollamaModel,
      if (ollamaApiKey != null) 'ollama_api_key': ollamaApiKey,
      if (smarthomeProvider != null) 'smarthome_provider': smarthomeProvider,
      if (haUrl != null) 'ha_url': haUrl,
      if (haToken != null) 'ha_token': haToken,
      if (spotifySoloistApiKey != null)
        'spotify_soloist_api_key': spotifySoloistApiKey,
      if (spotifyClientId != null) 'spotify_client_id': spotifyClientId,
      if (spotifyClientSecret != null)
        'spotify_client_secret': spotifyClientSecret,
      if (spotifyRefreshToken != null)
        'spotify_refresh_token': spotifyRefreshToken,
      if (webhostEnabled != null) 'webhost_enabled': webhostEnabled,
      if (webhostPort != null) 'webhost_port': webhostPort,
      if (webhostSftpEnabled != null)
        'webhost_sftp_enabled': webhostSftpEnabled,
      if (webhostDeveloperSshEnabled != null)
        'webhost_developer_ssh_enabled': webhostDeveloperSshEnabled,
      if (webhostSshPublicKey != null)
        'webhost_ssh_public_key': webhostSshPublicKey,
      if (nasEnabled != null) 'nas_enabled': nasEnabled,
      if (nasShareName != null) 'nas_share_name': nasShareName,
      if (nasReadOnly != null) 'nas_read_only': nasReadOnly,
      if (audioPlaybackDevice != null)
        'audio_playback_device': audioPlaybackDevice,
      if (nasGuestOk != null) 'nas_guest_ok': nasGuestOk,
      if (nasUsername != null) 'nas_username': nasUsername,
      if (nasPassword != null) 'nas_password': nasPassword,
      if (kodiEnabled != null) 'kodi_enabled': kodiEnabled,
    };
  }

  void updateConfig({
    String? deviceName,
    String? userName,
    String? wakePhrase,
    String? language,
    String? llmProvider,
    String? geminiApiKey,
    String? geminiModel,
    String? googleClientId,
    String? googleClientSecret,
    String? openaiApiKey,
    String? openaiBaseUrl,
    String? openaiModel,
    String? groqApiKey,
    String? groqModel,
    String? ollamaEndpoint,
    String? ollamaModel,
    String? ollamaApiKey,
    String? smarthomeProvider,
    String? haUrl,
    String? haToken,
    String? spotifySoloistApiKey,
    String? spotifyClientId,
    String? spotifyClientSecret,
    String? spotifyRefreshToken,
    bool? webhostEnabled,
    int? webhostPort,
    bool? webhostSftpEnabled,
    bool? webhostDeveloperSshEnabled,
    String? webhostSshPublicKey,
    bool? nasEnabled,
    String? nasShareName,
    bool? nasReadOnly,
    bool? nasGuestOk,
    String? nasUsername,
    String? nasPassword,
    bool? kodiEnabled,
    String? audioPlaybackDevice,
  }) {
    if (userName != null) {
      this.userName = userName;
    }
    if (simulate) {
      Timer.run(() {
        if (!_disposed) {
          _configResponseController.add({
            'success': true,
            'message': 'Configuration saved (simulated).',
          });
        }
      });
      return;
    }
    if (_socket != null && _isConnected) {
      _send(
        buildConfigUpdatePayload(
          deviceName: deviceName,
          userName: userName,
          wakePhrase: wakePhrase,
          language: language,
          llmProvider: llmProvider,
          geminiApiKey: geminiApiKey,
          geminiModel: geminiModel,
          googleClientId: googleClientId,
          googleClientSecret: googleClientSecret,
          openaiApiKey: openaiApiKey,
          openaiBaseUrl: openaiBaseUrl,
          openaiModel: openaiModel,
          groqApiKey: groqApiKey,
          groqModel: groqModel,
          ollamaEndpoint: ollamaEndpoint,
          ollamaModel: ollamaModel,
          ollamaApiKey: ollamaApiKey,
          smarthomeProvider: smarthomeProvider,
          haUrl: haUrl,
          haToken: haToken,
          spotifySoloistApiKey: spotifySoloistApiKey,
          spotifyClientId: spotifyClientId,
          spotifyClientSecret: spotifyClientSecret,
          spotifyRefreshToken: spotifyRefreshToken,
          webhostEnabled: webhostEnabled,
          webhostPort: webhostPort,
          webhostSftpEnabled: webhostSftpEnabled,
          webhostDeveloperSshEnabled: webhostDeveloperSshEnabled,
          webhostSshPublicKey: webhostSshPublicKey,
          nasEnabled: nasEnabled,
          nasShareName: nasShareName,
          nasReadOnly: nasReadOnly,
          nasGuestOk: nasGuestOk,
          nasUsername: nasUsername,
          nasPassword: nasPassword,
          kodiEnabled: kodiEnabled,
          audioPlaybackDevice: audioPlaybackDevice,
        ),
      );
    }
  }

  void importDocuments() {
    _send({'type': 'documents_import'});
  }

  void requestDocuments() {
    _send({'type': 'documents_list'});
  }

  void requestDocumentContent(int id) {
    _send({'type': 'document_get', 'id': id});
  }

  void sendKodiCommand(String action) {
    _send({'type': 'kodi_command', 'action': action});
  }

  void downloadBinary(String id) {
    if (simulate) {
      Timer.run(() {
        if (!_disposed) {
          _downloadBinaryController.add({
            'id': id,
            'state': 'installed',
            'message': 'Installed $id (simulated).',
          });
        }
      });
      return;
    }
    _send({'type': 'download_binary', 'id': id});
  }

  void requestOtaStatus() {
    if (simulate) {
      if (currentOta.currentVersion.isEmpty) {
        _emitOta(
          const OtaUpdateState(
            phase: OtaUpdatePhase.idle,
            currentVersion: 'v0.1.0-sim',
          ),
        );
      }
      return;
    }
    _send({'type': 'ota_command', 'action': 'status'});
  }

  void checkForOtaUpdate() {
    if (simulate) {
      _emitOta(
        OtaUpdateState(
          phase: OtaUpdatePhase.checking,
          currentVersion: currentOta.currentVersion.isEmpty
              ? 'v0.1.0-sim'
              : currentOta.currentVersion,
          message: 'Checking for updates...',
        ),
      );
      Timer(const Duration(milliseconds: 250), () {
        if (!_disposed) {
          _emitOta(
            OtaUpdateState(
              phase: OtaUpdatePhase.available,
              currentVersion: currentOta.currentVersion.isEmpty
                  ? 'v0.1.0-sim'
                  : currentOta.currentVersion,
              latestVersion: 'v0.2.0',
              releaseNotes: 'Improved voice trigger stability, faster responses, and Display size settings.',
              assetSizeBytes: 18 * 1024 * 1024,
              message: 'Victoria v0.2.0 is ready to install.',
            ),
          );
        }
      });
      return;
    }
    _send({'type': 'ota_command', 'action': 'check'});
  }

  void installOtaUpdate({String? tag}) {
    final targetTag = (tag != null && tag.trim().isNotEmpty)
        ? tag.trim()
        : (currentOta.latestVersion.isNotEmpty
              ? currentOta.latestVersion
              : 'latest');
    if (simulate) {
      _emitOta(
        OtaUpdateState(
          phase: OtaUpdatePhase.installing,
          currentVersion: currentOta.currentVersion,
          latestVersion: targetTag,
          releaseNotes: currentOta.releaseNotes,
          assetSizeBytes: currentOta.assetSizeBytes,
          message: 'Installing Victoria $targetTag (simulated)...',
        ),
      );
      Timer(const Duration(milliseconds: 400), () {
        if (!_disposed) {
          _emitOta(
            OtaUpdateState(
              phase: OtaUpdatePhase.upToDate,
              currentVersion: targetTag,
              latestVersion: targetTag,
              message: 'Your device is up to date.',
            ),
          );
        }
      });
      return;
    }
    _send({'type': 'ota_command', 'action': 'install', 'tag': targetTag});
  }

  void _emitOta(OtaUpdateState next) {
    currentOta = next;
    if (!_disposed) {
      _otaController.add(next);
    }
  }

  void startOAuth(String provider) {
    _send({'type': 'start_oauth', 'provider': provider});
  }

  void submitOAuthCallback(String provider, String callbackUrl) {
    _send({
      'type': 'oauth_callback',
      'provider': provider,
      'callback_url': callbackUrl,
    });
  }

  void startSetupPortal({String? page}) {
    final suffix = (page != null && page.isNotEmpty) ? page : '';
    final simPort = suffix == 'spotify'
        ? 13337
        : (suffix == 'webhost' ? 13336 : 8888);
    if (simulate) {
      _setupPortalController.add({
        'active': true,
        'url': 'http://127.0.0.1:$simPort/$suffix',
      });
      return;
    }
    _send({
      'type': 'start_setup_portal',
      if (suffix.isNotEmpty) 'page': suffix,
    });
  }

  void stopSetupPortal() {
    if (simulate) {
      _setupPortalController.add({'active': false, 'url': ''});
      return;
    }
    _send({'type': 'stop_setup_portal'});
  }

  void startWakeEnroll(String phrase) {
    if (simulate) {
      _simEnrollTimer?.cancel();
      final clean = phrase.trim().isEmpty ? 'Hey Victoria' : phrase.trim();
      final prompts = <String>[
        clean,
        clean,
        '$clean, remind me to buy clothes in 2 hours',
      ];
      var step = 0;
      _wakeEnrollController.add({
        'step': 0,
        'total': prompts.length,
        'prompt': prompts[0],
        'heard': '',
        'learned_alias': '',
        'done': false,
      });
      _simEnrollTimer = Timer.periodic(const Duration(seconds: 2), (t) {
        if (_disposed) {
          t.cancel();
          return;
        }
        final heard = prompts[step];
        step += 1;
        final done = step >= prompts.length;
        if (done) {
          t.cancel();
        }
        _wakeEnrollController.add({
          'step': step,
          'total': prompts.length,
          'prompt': done ? prompts.last : prompts[step],
          'heard': heard,
          'learned_alias': clean.toLowerCase(),
          'done': done,
        });
      });
      return;
    }
    _send({'type': 'wake_enroll_start', 'phrase': phrase});
  }

  void stopWakeEnroll() {
    _simEnrollTimer?.cancel();
    _simEnrollTimer = null;
    if (simulate) return;
    _send({'type': 'wake_enroll_stop'});
  }

  void dispose() {
    _disposed = true;
    _reconnectTimer?.cancel();
    _speechTimeoutTimer?.cancel();
    _simEnrollTimer?.cancel();
    _socket?.destroy();
    connection.dispose();
    _eventController.close();
    _mediaController.close();
    _deviceController.close();
    _languageController.close();
    _audioLevelController.close();
    _timerController.close();
    _configResponseController.close();
    _oauthPromptController.close();
    _oauthSuccessController.close();
    _setupPortalController.close();
    _wakeEnrollController.close();
    _usbStorageController.close();
    _documentsController.close();
    _documentContentController.close();
    _downloadBinaryController.close();
    _otaController.close();
    _navigateController.close();
  }

  void _connect() async {
    if (_disposed) return;

    try {
      final socket = await Socket.connect(
        host,
        port,
        timeout: const Duration(seconds: 2),
      );
      if (_disposed) {
        socket.destroy();
        return;
      }
      _socket = socket;
      _isConnected = true;
      connection.value = true;

      // Register client with daemon
      final hello = jsonEncode({
        'type': 'client_hello',
        'client': 'victoria-flutter-gui',
        if (authToken != null && authToken!.isNotEmpty) 'auth_token': authToken,
      });
      socket.writeln(hello);
      socket.writeln(jsonEncode({'type': 'get_devices'}));
      socket.writeln(jsonEncode({'type': 'get_media_status'}));
      socket.writeln(jsonEncode({'type': 'get_timers'}));

      socket
          .cast<List<int>>()
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            onMessage,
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
    if (!_disposed) {
      connection.value = false;
    }
    _socket?.destroy();
    _socket = null;

    if (!_disposed && (_reconnectTimer == null || !_reconnectTimer!.isActive)) {
      _reconnectTimer = Timer(const Duration(seconds: 2), _connect);
    }
  }

  @visibleForTesting
  void onMessage(String line) {
    if (line.trim().isEmpty) return;

    try {
      final json = jsonDecode(line) as Map<String, dynamic>;
      final type = json['type'] as String?;

      switch (type) {
        case 'auth_error':
          _onDisconnected();
          break;

        case 'trigger_detected':
          final triggerType = json['trigger_type'] as String?;
          if (triggerType == 'energy_peak') {
            // In phrase-gate mode, raw energy peaks are not yet confirmed wake
            // words; wait for wake_word, wake_prompt, or utterance_transcribed
            // so room noise does not pop open the listening overlay.
            break;
          }
          _speechTimeoutTimer?.cancel();
          lastQuery = null;
          lastResponse = null;
          _updateState(AssistantState.listening);
          final listenSeconds = triggerType == 'followup' ? 8 : 15;
          _speechTimeoutTimer = Timer(Duration(seconds: listenSeconds), () {
            if (currentState == AssistantState.listening) {
              _updateState(AssistantState.idle);
            }
          });
          break;

        case 'partial_transcript':
          final partial = (json['text'] as String?)?.trim();
          if (partial != null &&
              partial.isNotEmpty &&
              currentState == AssistantState.listening) {
            lastQuery = partial;
            _updateState(AssistantState.listening, query: lastQuery);
          }
          break;

        case 'navigate':
          final target = (json['target'] as String?)?.trim().toLowerCase();
          if (target != null && target.isNotEmpty) {
            _navigateController.add(target);
          }
          break;

        case 'text_query':
        case 'utterance_transcribed':
          _speechTimeoutTimer?.cancel();
          lastQuery = json['text'] as String?;
          _updateState(AssistantState.thinking, query: lastQuery);
          _speechTimeoutTimer = Timer(const Duration(seconds: 35), () {
            if (currentState == AssistantState.thinking) {
              _updateState(AssistantState.idle);
            }
          });
          break;

        case 'assistant_response':
          lastQuery = json['query'] as String?;
          lastResponse = json['response'] as String?;
          final rawCard = json['card'];
          lastCard = rawCard is Map ? Map<String, dynamic>.from(rawCard) : null;
          // The wake gate answers with a hint, not an answer; showing it as a
          // reply makes it look like the assistant misunderstood the question.
          if (json['source'] == 'wake_gate') {
            _updateState(AssistantState.idle);
            _speechTimeoutTimer?.cancel();
            _speechTimeoutTimer = Timer(const Duration(seconds: 4), () {
              if (lastResponse == json['response']) {
                lastResponse = null;
                _updateState(AssistantState.idle);
              }
            });
            break;
          }
          if (json['source'] == 'wake_prompt') {
            lastQuery = null;
            lastResponse = null;
            _updateState(AssistantState.listening);
            _speechTimeoutTimer?.cancel();
            _speechTimeoutTimer = Timer(const Duration(seconds: 15), () {
              if (currentState == AssistantState.listening) {
                _updateState(AssistantState.idle);
              }
            });
            break;
          }
          _updateState(
            AssistantState.speaking,
            query: lastQuery,
            response: lastResponse,
            card: lastCard,
          );

          // Return to idle after the response display duration
          _speechTimeoutTimer?.cancel();
          final durationMs = ((lastResponse?.length ?? 20) * 80).clamp(
            6000,
            35000,
          );
          _speechTimeoutTimer = Timer(Duration(milliseconds: durationMs), () {
            if (currentState == AssistantState.speaking) {
              _updateState(AssistantState.idle);
            }
          });
          break;

        case 'playback_done':
          if (currentState == AssistantState.speaking) {
            _speechTimeoutTimer?.cancel();
            _updateState(AssistantState.idle);
          }
          break;

        case 'utterance_rejected':
          _speechTimeoutTimer?.cancel();
          _updateState(AssistantState.idle);
          break;

        case 'media_status':
          currentMedia = MediaState.fromJson(json);
          _mediaController.add(currentMedia);
          break;

        case 'device_state_changed':
          final devId = json['id'] as String?;
          final devState = json['state'] as String?;
          if (devId != null && devState != null) {
            final idx = devices.indexWhere((d) => d.id == devId);
            if (idx != -1) {
              final rawAttributes = json['attributes'];
              final attributes = rawAttributes is Map
                  ? Map<String, dynamic>.from(rawAttributes)
                  : devices[idx].attributes;
              devices[idx] = SmartHomeDeviceState(
                id: devices[idx].id,
                name: devices[idx].name,
                deviceType: devices[idx].deviceType,
                state: devState,
                room: devices[idx].room,
                attributes: attributes,
              );
              _deviceController.add(List.from(devices));
            }
          }
          break;

        case 'audio_level':
          _audioLevelController.add(
            AudioLevel(
              rms: (json['rms'] as num?)?.toDouble() ?? 0.0,
              virtualSource: json['virtual_source'] as bool? ?? false,
              unavailable: json['unavailable'] as bool? ?? false,
            ),
          );
          break;

        case 'timer_update':
          final rawTimers = json['timers'];
          if (rawTimers is List) {
            final parsed = <ActiveTimer>[];
            for (final item in rawTimers) {
              if (item is Map) {
                parsed.add(
                  ActiveTimer.fromJson(Map<String, dynamic>.from(item)),
                );
              }
            }
            timers = parsed;
            _timerController.add(List.from(timers));
          }
          break;

        case 'device_list':
          final rawDevices = json['devices'];
          if (rawDevices is List) {
            final parsed = <SmartHomeDeviceState>[];
            for (final item in rawDevices) {
              if (item is Map) {
                parsed.add(
                  SmartHomeDeviceState.fromJson(
                    Map<String, dynamic>.from(item),
                  ),
                );
              }
            }
            devices = parsed;
            _deviceController.add(List.from(devices));
          }
          break;

        case 'config_response':
          _configResponseController.add(json);
          break;

        case 'oauth_prompt':
          _oauthPromptController.add(json);
          break;

        case 'oauth_success':
          final provider = json['provider'] as String? ?? 'auth';
          _oauthSuccessController.add(provider);
          break;

        case 'setup_portal_status':
          _setupPortalController.add(json);
          break;

        case 'wake_enroll_status':
          _wakeEnrollController.add(json);
          break;

        case 'usb_storage_changed':
          currentUsb = UsbStorageState.fromJson(json);
          _usbStorageController.add(currentUsb);
          break;

        case 'documents':
          final rawDocs = json['documents'] as List<dynamic>? ?? const [];
          documents = rawDocs
              .whereType<Map<String, dynamic>>()
              .map(DocumentSummary.fromJson)
              .toList();
          _documentsController.add(List.unmodifiable(documents));
          break;

        case 'document_content':
          _documentContentController.add(DocumentContent.fromJson(json));
          break;

        case 'download_binary_status':
          _downloadBinaryController.add(json);
          break;

        case 'ota_status':
          _emitOta(OtaUpdateState.fromJson(json));
          break;
      }
    } catch (_) {
      // Discard malformed IPC frames
    }
  }

  void _updateState(
    AssistantState state, {
    String? query,
    String? response,
    Map<String, dynamic>? card,
  }) {
    currentState = state;
    if (state == AssistantState.listening || state == AssistantState.thinking) {
      lastCard = null;
    }
    _eventController.add(
      AssistantEvent(
        state: state,
        query: query ?? lastQuery,
        response: response ?? lastResponse,
        card: card ?? (state == AssistantState.speaking ? lastCard : null),
      ),
    );
  }

  void toggleDevice(String deviceId) {
    final idx = devices.indexWhere((d) => d.id == deviceId);
    if (idx != -1) {
      final current = devices[idx];
      if (current.deviceType == 'sensor') return;
      final nextState = current.deviceType == 'lock'
          ? (current.state == 'locked' ? 'unlocked' : 'locked')
          : (current.isOn ? 'off' : 'on');
      devices[idx] = SmartHomeDeviceState(
        id: current.id,
        name: current.name,
        deviceType: current.deviceType,
        state: nextState,
        room: current.room,
        attributes: current.attributes,
      );
      _deviceController.add(List.from(devices));

      // Send to daemon if connected
      if (_socket != null && _isConnected) {
        _send({
          'type': 'device_command',
          'device_id': deviceId,
          'state': nextState,
        });
      }
    }
  }

  void setDeviceBrightness(String deviceId, int percent) {
    final idx = devices.indexWhere((d) => d.id == deviceId);
    if (idx == -1) return;
    final current = devices[idx];
    final value = percent.clamp(1, 100).toInt();
    devices[idx] = SmartHomeDeviceState(
      id: current.id,
      name: current.name,
      deviceType: current.deviceType,
      state: 'on',
      room: current.room,
      attributes: {
        ...current.attributes,
        'brightness': (value * 255 / 100).round(),
      },
    );
    _deviceController.add(List.from(devices));

    _send({
      'type': 'device_command',
      'device_id': deviceId,
      'state': 'on',
      'brightness': value,
    });
  }

  void sendMediaCommand(String action) {
    _send({'type': 'media_command', 'action': action});
  }

  void requestMediaStatus() {
    _send({'type': 'get_media_status'});
  }

  void setAudioMonitor(bool enabled) {
    _send({'type': 'audio_monitor', 'enabled': enabled});
  }

  void testSpeaker(String name) {
    _send({'type': 'speak_test', 'name': name, 'language': _language});
  }

  void stopAudio() {
    _send({'type': 'stop_audio'});
  }

  void startListening() {
    if (simulate) {
      lastQuery = null;
      lastResponse = null;
      _updateState(AssistantState.listening);
      return;
    }
    _send({'type': 'start_listening'});
  }

  void cancelListening() {
    _speechTimeoutTimer?.cancel();
    if (currentState == AssistantState.listening) {
      _updateState(AssistantState.idle);
    }
    if (!simulate) {
      _send({'type': 'cancel_listening'});
    }
  }

  void sendTextQuery(String text) {
    final cleaned = text.trim();
    if (cleaned.isEmpty) return;
    lastQuery = cleaned;
    _updateState(AssistantState.thinking, query: cleaned);
    if (simulate) {
      Future.delayed(const Duration(milliseconds: 250), () {
        if (!_disposed) {
          simulateState(
            AssistantState.speaking,
            query: cleaned,
            response: 'Simulated reply to: $cleaned',
          );
        }
      });
      return;
    }
    _send({'type': 'text_query', 'text': cleaned});
  }

  void setTimer(int seconds) {
    if (simulate && seconds > 0) {
      timers.add(
        ActiveTimer(
          id: _simTimerSeq++,
          label: 'Timer',
          triggerAtEpoch:
              (DateTime.now().millisecondsSinceEpoch / 1000.0) + seconds,
        ),
      );
      _timerController.add(List.from(timers));
      return;
    }
    if (seconds > 0) {
      _send({'type': 'timer_command', 'action': 'set', 'seconds': seconds});
    }
  }

  void cancelTimer(int id) {
    if (simulate) {
      timers.removeWhere((t) => t.id == id);
      _timerController.add(List.from(timers));
      return;
    }
    _send({'type': 'timer_command', 'action': 'cancel', 'id': id});
  }

  void togglePlayback() {
    if (!currentMedia.isConfigured) return;
    final nextPlaying = !currentMedia.isPlaying;
    currentMedia = MediaState(
      isConfigured: currentMedia.isConfigured,
      isPlaying: nextPlaying,
      title: currentMedia.title,
      artist: currentMedia.artist,
      album: currentMedia.album,
      albumArtUrl: currentMedia.albumArtUrl,
      trackId: currentMedia.trackId,
      progressMs: currentMedia.progressAt(DateTime.now()),
      durationMs: currentMedia.durationMs,
      volumePercent: currentMedia.volumePercent,
      deviceName: currentMedia.deviceName,
      deviceId: currentMedia.deviceId,
      accessToken: currentMedia.accessToken,
      receivedAt: DateTime.now(),
    );
    _mediaController.add(currentMedia);
    sendMediaCommand(nextPlaying ? 'play' : 'pause');
  }

  void skipNext() {
    sendMediaCommand('next');
  }

  void skipPrevious() {
    sendMediaCommand('previous');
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
