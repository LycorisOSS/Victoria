//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:io';

import 'package:flutter/material.dart';

import 'services/daemon_client.dart';
import 'services/daemon_config.dart';
import 'theme.dart';
import 'widgets/assistant_screen.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();

  // Bound decoded image cache to 40 MB to prevent heap pressure on embedded systems
  PaintingBinding.instance.imageCache.maximumSizeBytes = 40 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 20;

  String? hostOverride;
  int? portOverride;
  String? authTokenOverride;
  String? configPath;
  bool simulateMode = Platform.environment['DAQIAO_SIMULATE'] == '1';

  for (int i = 0; i < args.length; i++) {
    if (args[i] == '--host' && i + 1 < args.length) {
      hostOverride = args[++i];
    } else if (args[i] == '--port' && i + 1 < args.length) {
      portOverride = int.tryParse(args[++i]);
    } else if (args[i] == '--auth-token' && i + 1 < args.length) {
      authTokenOverride = args[++i];
    } else if (args[i] == '--config' && i + 1 < args.length) {
      configPath = args[++i];
    } else if (args[i] == '--simulate') {
      simulateMode = true;
    }
  }

  final settings = loadDaemonConnectionSettings(configPath: configPath);
  final displaySettings = loadDisplaySettings(configPath: configPath);
  final assistantSettings = loadAssistantSettings(configPath: configPath);

  final daemonService = DaemonService(
    host: hostOverride ?? settings.host,
    port: portOverride ?? settings.port,
    authToken: authTokenOverride ?? settings.authToken,
    initialLanguage: assistantSettings.guiLanguage,
    simulate: simulateMode,
  );
  daemonService.start();

  runApp(
    DaqiaoApp(
      daemonService: daemonService,
      displaySettings: displaySettings,
    ),
  );
}

class DaqiaoApp extends StatelessWidget {
  final DaemonService daemonService;
  final DisplaySettings displaySettings;

  const DaqiaoApp({
    super.key,
    required this.daemonService,
    this.displaySettings = const DisplaySettings(),
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Daqiao Assistant',
      debugShowCheckedModeBanner: false,
      theme: DaqiaoTheme.dark(),
      home: AssistantScreen(
        daemonService: daemonService,
        displaySettings: displaySettings,
      ),
    );
  }
}
