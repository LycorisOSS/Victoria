//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/material.dart';

import 'services/daemon_client.dart';
import 'theme.dart';
import 'widgets/assistant_screen.dart';

void main(List<String> args) {
  WidgetsFlutterBinding.ensureInitialized();

  // Bound decoded image cache to 40 MB to prevent heap pressure on embedded systems
  PaintingBinding.instance.imageCache.maximumSizeBytes = 40 * 1024 * 1024;
  PaintingBinding.instance.imageCache.maximumSize = 20;

  String host = '127.0.0.1';
  int port = 48123;

  for (int i = 0; i < args.length; i++) {
    if (args[i] == '--host' && i + 1 < args.length) {
      host = args[i + 1];
    } else if (args[i] == '--port' && i + 1 < args.length) {
      port = int.tryParse(args[i + 1]) ?? 48123;
    }
  }

  final daemonService = DaemonService(host: host, port: port);
  daemonService.start();

  runApp(DaqiaoApp(daemonService: daemonService));
}

class DaqiaoApp extends StatelessWidget {
  final DaemonService daemonService;

  const DaqiaoApp({
    super.key,
    required this.daemonService,
  });

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Daqiao Assistant',
      debugShowCheckedModeBanner: false,
      theme: DaqiaoTheme.dark(),
      home: AssistantScreen(daemonService: daemonService),
    );
  }
}
