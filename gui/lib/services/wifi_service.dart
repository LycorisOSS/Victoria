//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<ProcessResult?> runProcessWithTimeout(
  String executable,
  List<String> args, {
  Duration timeout = const Duration(seconds: 25),
}) async {
  Process? process;
  try {
    process = await Process.start(executable, args);
    final stdoutFuture = utf8.decoder.bind(process.stdout).join();
    final stderrFuture = utf8.decoder.bind(process.stderr).join();
    final results = await Future.wait<dynamic>([
      process.exitCode,
      stdoutFuture,
      stderrFuture,
    ]).timeout(timeout);
    return ProcessResult(
      process.pid,
      results[0] as int,
      results[1] as String,
      results[2] as String,
    );
  } on ProcessException {
    return null;
  } on TimeoutException {
    process?.kill(ProcessSignal.sigkill);
    return null;
  }
}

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

class WifiStatus {
  final bool hasNetworkManager;
  final bool isOnline;
  final String summary;

  const WifiStatus({
    required this.hasNetworkManager,
    required this.isOnline,
    required this.summary,
  });
}

class WifiService {
  WifiService._();

  static bool get isSupported => Platform.isLinux;

  static Future<WifiStatus> checkStatus() async {
    if (!isSupported) {
      return const WifiStatus(
        hasNetworkManager: false,
        isOnline: false,
        summary: 'Wi-Fi tools are not available on this device.',
      );
    }
    final nm = await _run(['-t', '-f', 'STATE', 'general', 'status']);
    if (nm != null && nm.exitCode == 0) {
      final state = nm.stdout.toString().trim().toLowerCase();
      final online = state.startsWith('connected');
      return WifiStatus(
        hasNetworkManager: true,
        isOnline: online,
        summary: online ? 'Connected' : 'Disconnected',
      );
    }
    try {
      final interfaces = await NetworkInterface.list(
        includeLoopback: false,
        type: InternetAddressType.any,
      );
      if (interfaces.isNotEmpty) {
        final names = interfaces.map((i) => i.name).toSet().join(', ');
        return WifiStatus(
          hasNetworkManager: false,
          isOnline: true,
          summary: 'Online via $names (NetworkManager unavailable)',
        );
      }
    } catch (_) {}
    return const WifiStatus(
      hasNetworkManager: false,
      isOnline: false,
      summary: 'NetworkManager is not available.',
    );
  }

  static Future<bool> hasWifiAdapter() async {
    if (!isSupported) return false;
    final res = await _run(['-t', '-f', 'TYPE', 'device']);
    if (res == null || res.exitCode != 0) return false;
    return const LineSplitter()
        .convert(res.stdout.toString())
        .any((line) => line.trim() == 'wifi');
  }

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
      final rawSsid = fields[1];
      final ssid = rawSsid.isEmpty ? '<Hidden Network>' : rawSsid;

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

  static Future<String?> connect(
    String ssid,
    String password, {
    String security = '',
  }) async {
    if (!isSupported) return 'Wi-Fi tools are not available on this device.';

    if (password.isEmpty) {
      final upperSec = security.toUpperCase();
      if (upperSec.isNotEmpty && upperSec != '--') {
        return 'Password is required for $ssid.';
      }
      final result = await _run(['device', 'wifi', 'connect', '--', ssid]);
      return _error(result, ssid, password);
    }

    // "nmcli device wifi connect ... password" infers the security type from
    // the scan cache and fails with "802-11-wireless-security.key-mgmt:
    // property is missing" when it cannot. Build the profile explicitly.
    final upper = security.toUpperCase();
    final wpa3Only =
        (upper.contains('WPA3') || upper.contains('SAE')) &&
        !upper.contains('WPA2');
    final keyMgmt = wpa3Only ? 'sae' : 'wpa-psk';

    final existing = await _run(['connection', 'show', '--', ssid]);
    if (existing != null && existing.exitCode == 0) {
      final modified = await _run([
        'connection',
        'modify',
        '--',
        ssid,
        'connection.autoconnect',
        'yes',
        'wifi-sec.key-mgmt',
        keyMgmt,
        'wifi-sec.psk',
        password,
        'wifi-sec.psk-flags',
        '0',
      ]);
      final modError = _error(modified, ssid, password);
      if (modError != null) return modError;
    } else {
      final added = await _run([
        'connection',
        'add',
        'type',
        'wifi',
        'ifname',
        '*',
        'con-name',
        ssid,
        'ssid',
        ssid,
        'connection.autoconnect',
        'yes',
        'wifi-sec.key-mgmt',
        keyMgmt,
        'wifi-sec.psk',
        password,
        'wifi-sec.psk-flags',
        '0',
      ]);
      final addError = _error(added, ssid, password);
      if (addError != null) return addError;
    }

    final activated = await _run(['connection', 'up', '--', ssid]);
    return _error(activated, ssid, password);
  }

  static Future<String?> activeSsid() async {
    if (!isSupported) return null;
    final res = await _run(['-t', '-f', 'ACTIVE,SSID', 'device', 'wifi']);
    if (res == null || res.exitCode != 0) return null;
    for (final line in const LineSplitter().convert(res.stdout.toString())) {
      final fields = _split(line);
      if (fields.length >= 2 && fields[0].trim() == 'yes') {
        final ssid = fields[1].trim();
        if (ssid.isNotEmpty) return ssid;
      }
    }
    return null;
  }

  static Future<String?> forget(String ssid) async {
    if (!isSupported) return 'Wi-Fi tools are not available on this device.';
    final target = ssid.trim();
    if (target.isEmpty) return 'No Wi-Fi network specified.';

    final list = await _run([
      '-t',
      '-f',
      'UUID,TYPE,NAME',
      'connection',
      'show',
    ]);
    if (list == null || list.exitCode != 0) {
      return _error(list, target, '');
    }

    final matchingUuids = <String>[];
    for (final line in const LineSplitter().convert(list.stdout.toString())) {
      final fields = _split(line);
      if (fields.length < 3) continue;
      final uuid = fields[0].trim();
      final type = fields[1].trim();
      final name = fields[2].trim();
      if (uuid.isEmpty || !type.contains('wireless')) continue;
      if (name == target) {
        matchingUuids.add(uuid);
        continue;
      }
      final prop = await _run([
        '-g',
        '802-11-wireless.ssid',
        'connection',
        'show',
        'uuid',
        uuid,
      ]);
      if (prop != null &&
          prop.exitCode == 0 &&
          prop.stdout.toString().trim() == target) {
        matchingUuids.add(uuid);
      }
    }

    if (matchingUuids.isEmpty) {
      return 'No saved profile found for $target.';
    }

    for (final uuid in matchingUuids) {
      final del = await _run(['connection', 'delete', 'uuid', uuid]);
      final err = _error(del, target, '');
      if (err != null) return err;
    }
    return null;
  }

  static String? _error(ProcessResult? result, String ssid, String password) {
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
    return runProcessWithTimeout(
      'nmcli',
      args,
      timeout: const Duration(seconds: 25),
    );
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
