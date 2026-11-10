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

DaemonConnectionSettings loadDaemonConnectionSettings({String? configPath}) {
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
      return parseDaemonConfigLines(file.readAsLinesSync());
    } catch (_) {
      return const DaemonConnectionSettings();
    }
  }
  return const DaemonConnectionSettings();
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
