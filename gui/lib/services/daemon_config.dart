//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:io';

class DaemonConnectionSettings {
  final String host;
  final int port;
  final String? authToken;

  const DaemonConnectionSettings({
    this.host = '127.0.0.1',
    this.port = 48123,
    this.authToken,
  });
}

class WeatherSettings {
  final double latitude;
  final double longitude;
  final String units;

  const WeatherSettings({
    this.latitude = 21.0285,
    this.longitude = 105.8542,
    this.units = 'metric',
  });

  String get temperatureUnit => units == 'imperial' ? '°F' : '°C';
}

class AssistantSettings {
  final String deviceName;
  final String userName;
  final String language;
  final String llmProvider;
  final String geminiApiKey;
  final String geminiModel;
  final String googleClientId;
  final String googleClientSecret;
  final String googleRefreshToken;
  final String openaiApiKey;
  final String openaiBaseUrl;
  final String openaiModel;
  final String groqApiKey;
  final String groqModel;
  final String ollamaEndpoint;
  final String ollamaModel;
  final String ollamaApiKey;
  final String smartHomeProvider;
  final String haUrl;
  final String haToken;
  final String spotifySoloistApiKey;
  final String spotifySoloistWsUrl;
  final String spotifyClientId;
  final String spotifyClientSecret;
  final String spotifyRefreshToken;
  final bool webhostEnabled;
  final int webhostPort;
  final bool webhostSftpEnabled;
  final bool webhostDeveloperSshEnabled;
  final String webhostSshPublicKey;
  final bool nasEnabled;
  final String nasShareName;
  final bool nasReadOnly;
  final bool nasGuestOk;
  final String nasUsername;
  final String nasPassword;
  final bool kodiEnabled;
  final String audioPlaybackDevice;

  const AssistantSettings({
    this.deviceName = 'Victoria',
    this.userName = '',
    this.language = '',
    this.llmProvider = 'gemini',
    this.geminiApiKey = '',
    this.geminiModel = 'gemini-flash-latest',
    this.googleClientId = '',
    this.googleClientSecret = '',
    this.googleRefreshToken = '',
    this.openaiApiKey = '',
    this.openaiBaseUrl = 'https://api.openai.com/v1',
    this.openaiModel = 'gpt-4o-mini',
    this.groqApiKey = '',
    this.groqModel = 'llama-3.3-70b-versatile',
    this.ollamaEndpoint = 'http://localhost:11434/v1',
    this.ollamaModel = 'qwen2.5:0.5b',
    this.ollamaApiKey = '',
    this.smartHomeProvider = 'homeassistant',
    this.haUrl = 'http://localhost:8123',
    this.haToken = '',
    this.spotifySoloistApiKey = '',
    this.spotifySoloistWsUrl = 'ws://127.0.0.1:9455',
    this.spotifyClientId = '',
    this.spotifyClientSecret = '',
    this.spotifyRefreshToken = '',
    this.webhostEnabled = false,
    this.webhostPort = 8080,
    this.webhostSftpEnabled = false,
    this.webhostDeveloperSshEnabled = false,
    this.webhostSshPublicKey = '',
    this.nasEnabled = false,
    this.nasShareName = 'victoria',
    this.nasReadOnly = false,
    this.nasGuestOk = false,
    this.nasUsername = 'victoria',
    this.nasPassword = '',
    this.kodiEnabled = false,
    this.audioPlaybackDevice = 'auto',
  });

  bool get hasGeminiApiKey => geminiApiKey.isNotEmpty;
  bool get hasGoogleClientSecret => googleClientSecret.isNotEmpty;
  bool get hasGoogleRefreshToken => googleRefreshToken.isNotEmpty;
  bool get hasOpenAiApiKey => openaiApiKey.isNotEmpty;
  bool get hasGroqApiKey => groqApiKey.isNotEmpty;
  bool get hasOllamaApiKey => ollamaApiKey.isNotEmpty;
  bool get hasLocalOllamaEndpoint =>
      ollamaEndpoint.isNotEmpty &&
      ollamaEndpoint != 'http://localhost:11434/v1';
  bool get hasHaToken => haToken.isNotEmpty;
  bool get hasSpotifySoloistApiKey => spotifySoloistApiKey.isNotEmpty;
  bool get hasSpotifyWebApi =>
      spotifyClientId.isNotEmpty && spotifyRefreshToken.isNotEmpty;

  String get guiLanguage {
    final base = language.toLowerCase().split('-').first;
    switch (base) {
      case 'vi':
        return 'vi-VN';
      case 'en':
        return 'en-US';
      case 'ja':
        return 'ja-JP';
      default:
        return 'vi-VN';
    }
  }
}

class DisplaySettings {
  final int dimAfterSeconds;
  final int blankAfterSeconds;
  final bool wakeOnVoice;
  final String wakePhrase;
  final int displayDpi;
  final double displayScale;
  final double fontScale;

  const DisplaySettings({
    this.dimAfterSeconds = 60,
    this.blankAfterSeconds = 180,
    this.wakeOnVoice = true,
    this.wakePhrase = 'hey victoria',
    this.displayDpi = 0,
    this.displayScale = 1.0,
    this.fontScale = 1.0,
  });

  DisplaySettings copyWith({
    int? dimAfterSeconds,
    int? blankAfterSeconds,
    bool? wakeOnVoice,
    String? wakePhrase,
    int? displayDpi,
    double? displayScale,
    double? fontScale,
  }) {
    return DisplaySettings(
      dimAfterSeconds: dimAfterSeconds ?? this.dimAfterSeconds,
      blankAfterSeconds: blankAfterSeconds ?? this.blankAfterSeconds,
      wakeOnVoice: wakeOnVoice ?? this.wakeOnVoice,
      wakePhrase: wakePhrase ?? this.wakePhrase,
      displayDpi: displayDpi ?? this.displayDpi,
      displayScale: displayScale ?? this.displayScale,
      fontScale: fontScale ?? this.fontScale,
    );
  }
}

String? activeConfigPath;

String? _cachedConfigFilePath;
DateTime? _cachedConfigModified;
int? _cachedConfigSize;
List<String>? _cachedConfigLines;

void clearDaemonConfigCache() {
  _cachedConfigFilePath = null;
  _cachedConfigModified = null;
  _cachedConfigSize = null;
  _cachedConfigLines = null;
}

List<String>? _readConfigLines({String? configPath}) {
  final home = Platform.environment['HOME'] ?? '';
  final effectivePath = (configPath != null && configPath.isNotEmpty)
      ? configPath
      : activeConfigPath;
  final candidates = <String>[
    if (effectivePath != null && effectivePath.isNotEmpty) effectivePath,
    'victoria.toml',
    if (home.isNotEmpty) '$home/.config/victoria/victoria.toml',
    '/etc/victoria/victoria.toml',
  ];

  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    try {
      final stat = file.statSync();
      if (_cachedConfigFilePath == path &&
          _cachedConfigModified == stat.modified &&
          _cachedConfigSize == stat.size &&
          _cachedConfigLines != null) {
        return _cachedConfigLines;
      }
      final lines = file.readAsLinesSync();
      _cachedConfigFilePath = path;
      _cachedConfigModified = stat.modified;
      _cachedConfigSize = stat.size;
      _cachedConfigLines = lines;
      return lines;
    } catch (_) {
      continue;
    }
  }
  return null;
}

/// Marker written once setup finishes. Its presence, not the availability of
/// a provider key, decides whether the wizard is shown on boot.
class SetupState {
  static const _fileName = '.setup-complete';

  static String? _markerPath() {
    final home = Platform.environment['HOME'] ?? '';
    if (home.isEmpty) return null;
    return '$home/.config/victoria/$_fileName';
  }

  static bool isComplete() {
    final path = _markerPath();
    if (path == null) return true;
    return File(path).existsSync();
  }

  static void markComplete() {
    final path = _markerPath();
    if (path == null) return;
    try {
      File(path).createSync(recursive: true);
    } catch (_) {
      // A read-only home must not trap the user in the wizard.
    }
  }
}

DaemonConnectionSettings loadDaemonConnectionSettings({String? configPath}) {
  final lines = _readConfigLines(configPath: configPath);
  if (lines == null) return const DaemonConnectionSettings();
  return parseDaemonConfigLines(lines);
}

WeatherSettings loadWeatherSettings({String? configPath}) {
  final lines = _readConfigLines(configPath: configPath);
  if (lines == null) return const WeatherSettings();
  return parseWeatherConfigLines(lines);
}

DisplaySettings loadDisplaySettings({String? configPath}) {
  final lines = _readConfigLines(configPath: configPath);
  if (lines == null) return const DisplaySettings();
  return parseDisplayConfigLines(lines);
}

AssistantSettings loadAssistantSettings({String? configPath}) {
  final lines = _readConfigLines(configPath: configPath);
  if (lines == null) return const AssistantSettings();
  return parseAssistantConfigLines(lines);
}

AssistantSettings parseAssistantConfigLines(List<String> lines) {
  var deviceName = 'Victoria';
  var userName = '';
  var i18nLanguage = '';
  var speechLanguage = '';
  var llmProvider = 'gemini';
  var geminiApiKey = '';
  var geminiModel = 'gemini-flash-latest';
  var googleClientId = '';
  var googleClientSecret = '';
  var googleRefreshToken = '';
  var openaiApiKey = '';
  var openaiBaseUrl = 'https://api.openai.com/v1';
  var openaiModel = 'gpt-4o-mini';
  var groqApiKey = '';
  var groqModel = 'llama-3.3-70b-versatile';
  var ollamaEndpoint = 'http://localhost:11434/v1';
  var ollamaModel = 'qwen2.5:0.5b';
  var ollamaApiKey = '';
  var smartHomeProvider = 'homeassistant';
  var haUrl = 'http://localhost:8123';
  var haToken = '';
  var spotifySoloistApiKey = '';
  var spotifySoloistWsUrl = 'ws://127.0.0.1:9455';
  var spotifyClientId = '';
  var spotifyClientSecret = '';
  var spotifyRefreshToken = '';
  var webhostEnabled = false;
  var webhostPort = 8080;
  var webhostSftpEnabled = false;
  var webhostDeveloperSshEnabled = false;
  var webhostSshPublicKey = '';
  var nasEnabled = false;
  var nasShareName = 'victoria';
  var nasReadOnly = false;
  var nasGuestOk = false;
  var nasUsername = 'victoria';
  var nasPassword = '';
  var kodiEnabled = false;
  var audioPlaybackDevice = 'auto';

  var section = '';
  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      section = _parseTomlSection(line);
      continue;
    }

    final entry = _parseTomlEntry(line);
    if (entry == null) continue;

    switch (section) {
      case '[device]':
        if (entry.key == 'name' && entry.value.isNotEmpty) {
          deviceName = entry.value;
        }
        break;
      case '[user]':
        if (entry.key == 'name') userName = entry.value;
        break;
      case '[brain]':
        if (entry.key == 'default_provider') {
          final normalized = _normalizeLlmProvider(entry.value);
          if (normalized.isNotEmpty) {
            llmProvider = normalized;
          }
        }
        break;
      case '[i18n]':
        if (entry.key == 'default_language') i18nLanguage = entry.value;
        break;
      case '[speech]':
        if (entry.key == 'language') speechLanguage = entry.value;
        break;
      case '[providers.gemini]':
        if (entry.key == 'api_key') {
          geminiApiKey = entry.value;
        } else if (entry.key == 'model' && entry.value.isNotEmpty) {
          geminiModel = entry.value;
        }
        break;
      case '[google]':
        if (entry.key == 'client_id') {
          googleClientId = entry.value;
        } else if (entry.key == 'client_secret') {
          googleClientSecret = entry.value;
        } else if (entry.key == 'refresh_token') {
          googleRefreshToken = entry.value;
        }
        break;
      case '[providers.openai]':
        if (entry.key == 'api_key') {
          openaiApiKey = entry.value;
        } else if (entry.key == 'base_url' && entry.value.isNotEmpty) {
          openaiBaseUrl = entry.value;
        } else if (entry.key == 'model' && entry.value.isNotEmpty) {
          openaiModel = entry.value;
        }
        break;
      case '[providers.groq]':
        if (entry.key == 'api_key') {
          groqApiKey = entry.value;
        } else if (entry.key == 'model' && entry.value.isNotEmpty) {
          groqModel = entry.value;
        }
        break;
      case '[providers.ollama]':
        if (entry.key == 'base_url' && entry.value.isNotEmpty) {
          ollamaEndpoint = entry.value;
        } else if (entry.key == 'model' && entry.value.isNotEmpty) {
          ollamaModel = entry.value;
        } else if (entry.key == 'api_key') {
          ollamaApiKey = entry.value;
        }
        break;
      case '[smarthome]':
        if (entry.key == 'provider' && entry.value.isNotEmpty) {
          smartHomeProvider = entry.value.toLowerCase();
        } else if (entry.key == 'ha_url' && entry.value.isNotEmpty) {
          haUrl = entry.value;
        } else if (entry.key == 'ha_token') {
          haToken = entry.value;
        }
        break;
      case '[spotify]':
        if (entry.key == 'soloist_api_key') {
          spotifySoloistApiKey = entry.value;
        } else if (entry.key == 'soloist_ws_url' && entry.value.isNotEmpty) {
          spotifySoloistWsUrl = entry.value;
        } else if (entry.key == 'client_id') {
          spotifyClientId = entry.value;
        } else if (entry.key == 'client_secret') {
          spotifyClientSecret = entry.value;
        } else if (entry.key == 'refresh_token') {
          spotifyRefreshToken = entry.value;
        }
        break;
      case '[audio]':
        if (entry.key == 'playback_device' && entry.value.isNotEmpty) {
          audioPlaybackDevice = entry.value;
        }
        break;
      case '[webhost]':
        if (entry.key == 'enabled') {
          webhostEnabled = entry.value.toLowerCase() == 'true';
        } else if (entry.key == 'port') {
          webhostPort = int.tryParse(entry.value) ?? 8080;
        } else if (entry.key == 'sftp_enabled') {
          webhostSftpEnabled = entry.value.toLowerCase() == 'true';
        } else if (entry.key == 'developer_ssh_enabled') {
          webhostDeveloperSshEnabled = entry.value.toLowerCase() == 'true';
        } else if (entry.key == 'ssh_public_key') {
          webhostSshPublicKey = entry.value;
        }
        break;
      case '[nas]':
        if (entry.key == 'enabled') {
          nasEnabled = entry.value.toLowerCase() == 'true';
        } else if (entry.key == 'share_name' && entry.value.isNotEmpty) {
          nasShareName = entry.value;
        } else if (entry.key == 'read_only') {
          nasReadOnly = entry.value.toLowerCase() == 'true';
        } else if (entry.key == 'guest_ok') {
          nasGuestOk = entry.value.toLowerCase() == 'true';
        } else if (entry.key == 'username' && entry.value.isNotEmpty) {
          nasUsername = entry.value;
        } else if (entry.key == 'password') {
          nasPassword = entry.value;
        }
        break;
      case '[kodi]':
        if (entry.key == 'enabled') {
          kodiEnabled = entry.value.toLowerCase() == 'true';
        }
        break;
    }
  }

  return AssistantSettings(
    deviceName: deviceName,
    userName: userName,
    language: i18nLanguage.isNotEmpty ? i18nLanguage : speechLanguage,
    llmProvider: llmProvider,
    geminiApiKey: geminiApiKey,
    geminiModel: geminiModel,
    googleClientId: googleClientId,
    googleClientSecret: googleClientSecret,
    googleRefreshToken: googleRefreshToken,
    openaiApiKey: openaiApiKey,
    openaiBaseUrl: openaiBaseUrl,
    openaiModel: openaiModel,
    groqApiKey: groqApiKey,
    groqModel: groqModel,
    ollamaEndpoint: ollamaEndpoint,
    ollamaModel: ollamaModel,
    ollamaApiKey: ollamaApiKey,
    smartHomeProvider: smartHomeProvider,
    haUrl: haUrl,
    haToken: haToken,
    spotifySoloistApiKey: spotifySoloistApiKey,
    spotifySoloistWsUrl: spotifySoloistWsUrl,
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
  );
}

DisplaySettings parseDisplayConfigLines(List<String> lines) {
  var dimAfterSeconds = 60;
  var blankAfterSeconds = 180;
  var wakeOnVoice = true;
  var wakePhrase = 'hey victoria';
  var displayDpi = 0;
  var displayScale = 1.0;
  var fontScale = 1.0;
  var section = '';

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      section = _parseTomlSection(line);
      continue;
    }

    final entry = _parseTomlEntry(line);
    if (entry == null) continue;

    if (section == '[wake]' &&
        entry.key == 'phrase' &&
        entry.value.isNotEmpty) {
      wakePhrase = entry.value;
      continue;
    }
    if (section != '[display]') continue;

    switch (entry.key) {
      case 'dim_after_seconds':
        final value = int.tryParse(entry.value);
        if (value != null && value >= 0) dimAfterSeconds = value;
        break;
      case 'blank_after_seconds':
        final value = int.tryParse(entry.value);
        if (value != null && value >= 0) blankAfterSeconds = value;
        break;
      case 'wake_on_voice':
        final value = entry.value.toLowerCase();
        if (value == 'true' || value == 'false') {
          wakeOnVoice = value == 'true';
        }
        break;
      case 'display_dpi':
        final value = int.tryParse(entry.value);
        if (value != null && (value == 0 || (value >= 120 && value <= 640))) {
          displayDpi = value;
        }
        break;
      case 'display_scale':
        final value = double.tryParse(entry.value);
        if (value != null && value >= 0.75 && value <= 1.60) {
          displayScale = value;
        }
        break;
      case 'font_scale':
        final value = double.tryParse(entry.value);
        if (value != null && value >= 0.75 && value <= 1.60) {
          fontScale = value;
        }
        break;
    }
  }

  return DisplaySettings(
    dimAfterSeconds: dimAfterSeconds,
    blankAfterSeconds: blankAfterSeconds,
    wakeOnVoice: wakeOnVoice,
    wakePhrase: wakePhrase,
    displayDpi: displayDpi,
    displayScale: displayScale,
    fontScale: fontScale,
  );
}

WeatherSettings parseWeatherConfigLines(List<String> lines) {
  var latitude = 21.0285;
  var longitude = 105.8542;
  var units = 'metric';
  var inWeatherSection = false;

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      final section = _parseTomlSection(line);
      inWeatherSection = section == '[weather]';
      continue;
    }
    if (!inWeatherSection) continue;

    final entry = _parseTomlEntry(line);
    if (entry == null) continue;

    switch (entry.key) {
      case 'latitude':
        final value = double.tryParse(entry.value);
        if (value != null) latitude = value;
        break;
      case 'longitude':
        final value = double.tryParse(entry.value);
        if (value != null) longitude = value;
        break;
      case 'units':
      case 'unit':
        final value = entry.value.toLowerCase();
        if (value == 'metric' || value == 'imperial') units = value;
        break;
    }
  }

  return WeatherSettings(
    latitude: latitude,
    longitude: longitude,
    units: units,
  );
}

DaemonConnectionSettings parseDaemonConfigLines(List<String> lines) {
  var host = '127.0.0.1';
  var port = 48123;
  String? authToken;
  var inDaemonSection = false;

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      final section = _parseTomlSection(line);
      inDaemonSection = section == '[daemon]';
      continue;
    }
    if (!inDaemonSection) continue;

    final entry = _parseTomlEntry(line);
    if (entry == null) continue;

    switch (entry.key) {
      case 'host':
        if (entry.value.isNotEmpty) host = entry.value;
        break;
      case 'port':
        final value = int.tryParse(entry.value);
        if (value != null && value > 0 && value <= 65535) port = value;
        break;
      case 'auth_token':
        authToken = entry.value.isEmpty ? null : entry.value;
        break;
    }
  }

  if (host == '0.0.0.0' || host == '::') {
    host = '127.0.0.1';
  }

  return DaemonConnectionSettings(host: host, port: port, authToken: authToken);
}

String _normalizeLlmProvider(String raw) {
  final normalized = raw.trim().toLowerCase();
  if (normalized == 'ollama') return 'local';
  return normalized;
}

String _parseTomlSection(String line) {
  final end = line.indexOf(']');
  if (end <= 0) return line;
  final inner = line
      .substring(1, end)
      .split('.')
      .map((part) => part.trim())
      .join('.');
  return '[$inner]';
}

class _TomlEntry {
  final String key;
  final String value;

  const _TomlEntry(this.key, this.value);
}

_TomlEntry? _parseTomlEntry(String line) {
  final equals = line.indexOf('=');
  if (equals <= 0) return null;

  final key = line.substring(0, equals).trim();
  final rawValue = line.substring(equals + 1).trim();
  if (rawValue.isEmpty) return _TomlEntry(key, '');

  if (rawValue.startsWith('"')) {
    final buffer = StringBuffer();
    var escaped = false;
    for (var i = 1; i < rawValue.length; i++) {
      final ch = rawValue[i];
      if (escaped) {
        switch (ch) {
          case '"':
            buffer.write('"');
            break;
          case '\\':
            buffer.write('\\');
            break;
          case 'n':
            buffer.write('\n');
            break;
          case 'r':
            buffer.write('\r');
            break;
          case 't':
            buffer.write('\t');
            break;
          case 'u':
            if (i + 4 < rawValue.length) {
              final code = int.tryParse(
                rawValue.substring(i + 1, i + 5),
                radix: 16,
              );
              if (code != null) {
                buffer.writeCharCode(code);
                i += 4;
                break;
              }
            }
            buffer.write('u');
            break;
          case 'U':
            if (i + 8 < rawValue.length) {
              final code = int.tryParse(
                rawValue.substring(i + 1, i + 9),
                radix: 16,
              );
              if (code != null && code <= 0x10FFFF) {
                buffer.writeCharCode(code);
                i += 8;
                break;
              }
            }
            buffer.write('U');
            break;
          default:
            buffer.write(ch);
        }
        escaped = false;
        continue;
      }
      if (ch == '\\') {
        escaped = true;
        continue;
      }
      if (ch == '"') {
        return _TomlEntry(key, buffer.toString());
      }
      buffer.write(ch);
    }
    return _TomlEntry(key, '');
  }

  if (rawValue.startsWith("'")) {
    final end = rawValue.indexOf("'", 1);
    if (end <= 0) return _TomlEntry(key, '');
    return _TomlEntry(key, rawValue.substring(1, end));
  }

  final comment = rawValue.indexOf('#');
  return _TomlEntry(
    key,
    (comment >= 0 ? rawValue.substring(0, comment) : rawValue).trim(),
  );
}
