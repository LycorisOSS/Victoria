//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

class WifiNetwork {
  final String ssid;
  final int signal;
  final String security;
  final bool inUse;

  const WifiNetwork({
    required this.ssid,
    required this.signal,
    required this.security,
    this.inUse = false,
  });

  bool get isOpen => security.isEmpty || security == '--';
}

class WifiService {
  WifiService._();

  static bool get isSupported => Platform.isLinux;

  static Future<List<WifiNetwork>> scan() async {
    if (!isSupported) return [];
    final result = await _run([
      '-t',
      '-f',
      'IN-USE,SSID,SIGNAL,SECURITY',
      'device',
      'wifi',
      'list',
      '--rescan',
      'yes',
    ]);
    if (result == null || result.exitCode != 0) return [];

    final networks = <String, WifiNetwork>{};
    for (final line in const LineSplitter().convert(result.stdout.toString())) {
      final fields = _split(line);
      if (fields.length < 4) continue;

      final inUse = fields[0].trim() == '*';
      final ssid = fields[1];
      if (ssid.isEmpty) continue;

      final network = WifiNetwork(
        ssid: ssid,
        signal: int.tryParse(fields[2]) ?? 0,
        security: fields[3],
        inUse: inUse,
      );
      final existing = networks[ssid];
      if (existing == null ||
          (network.inUse && !existing.inUse) ||
          (network.inUse == existing.inUse &&
              network.signal > existing.signal)) {
        networks[ssid] = network;
      }
    }

    final sorted = networks.values.toList()
      ..sort((a, b) {
        if (a.inUse != b.inUse) return a.inUse ? -1 : 1;
        return b.signal.compareTo(a.signal);
      });
    return sorted;
  }

  static Future<String?> connect(String ssid, String password) async {
    if (!isSupported) return 'Wi-Fi tools are not available on this device.';
    final args = ['device', 'wifi', 'connect', ssid];
    if (password.isNotEmpty) {
      args.addAll(['password', password]);
    }

    final result = await _run(args);
    if (result == null) return 'NetworkManager is not available.';
    if (result.exitCode == 0) return null;

    var message = result.stderr.toString().trim();
    if (message.isEmpty) message = result.stdout.toString().trim();
    if (message.isEmpty) message = 'Could not connect to $ssid.';
    if (password.isNotEmpty) {
      message = message.replaceAll(password, '****');
    }
    return message;
  }

  static Future<ProcessResult?> _run(List<String> args) async {
    try {
      return await Process.run('nmcli', args).timeout(
        const Duration(seconds: 25),
      );
    } on ProcessException {
      return null;
    } on TimeoutException {
      return null;
    }
  }

  static List<String> _split(String line) {
    final fields = <String>[];
    final buffer = StringBuffer();
    for (var i = 0; i < line.length; i++) {
      final char = line[i];
      if (char == '\\' && i + 1 < line.length) {
        buffer.write(line[++i]);
      } else if (char == ':') {
        fields.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    fields.add(buffer.toString());
    return fields;
  }
}
