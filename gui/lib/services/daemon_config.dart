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

class DisplaySettings {
  final int dimAfterSeconds;
  final int blankAfterSeconds;
  final bool wakeOnVoice;

  const DisplaySettings({
    this.dimAfterSeconds = 60,
    this.blankAfterSeconds = 180,
    this.wakeOnVoice = true,
  });
}

List<String>? _readConfigLines({String? configPath}) {
  final home = Platform.environment['HOME'] ?? '';
  final candidates = <String>[
    if (configPath != null && configPath.isNotEmpty) configPath,
    'daqiao.toml',
    if (home.isNotEmpty) '$home/.config/daqiao/daqiao.toml',
    '/etc/daqiao/daqiao.toml',
  ];

  for (final path in candidates) {
    final file = File(path);
    if (!file.existsSync()) continue;
    try {
      return file.readAsLinesSync();
    } catch (_) {
      return null;
    }
  }
  return null;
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

DisplaySettings parseDisplayConfigLines(List<String> lines) {
  var dimAfterSeconds = 60;
  var blankAfterSeconds = 180;
  var wakeOnVoice = true;
  var inDisplaySection = false;

  for (final rawLine in lines) {
    final line = rawLine.trim();
    if (line.isEmpty || line.startsWith('#')) continue;
    if (line.startsWith('[')) {
      final end = line.indexOf(']');
      final section = end > 0 ? line.substring(0, end + 1) : line;
      inDisplaySection = section == '[display]';
      continue;
    }
    if (!inDisplaySection) continue;

    final entry = _parseTomlEntry(line);
    if (entry == null) continue;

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
    }
  }

  return DisplaySettings(
    dimAfterSeconds: dimAfterSeconds,
    blankAfterSeconds: blankAfterSeconds,
    wakeOnVoice: wakeOnVoice,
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
      final end = line.indexOf(']');
      final section = end > 0 ? line.substring(0, end + 1) : line;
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
      final end = line.indexOf(']');
      final section = end > 0 ? line.substring(0, end + 1) : line;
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

  return DaemonConnectionSettings(
    host: host,
    port: port,
    authToken: authToken,
  );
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

  if (rawValue.startsWith('"') || rawValue.startsWith("'")) {
    final quote = rawValue[0];
    final end = rawValue.indexOf(quote, 1);
    if (end <= 0) return _TomlEntry(key, '');
    return _TomlEntry(key, rawValue.substring(1, end));
  }

  final comment = rawValue.indexOf('#');
  return _TomlEntry(
    key,
    (comment >= 0 ? rawValue.substring(0, comment) : rawValue).trim(),
  );
}
