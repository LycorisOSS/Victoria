//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io';

class BrowserLauncher {
  BrowserLauncher._();

  static Future<bool> open(String url) async {
    if (!Platform.isLinux) return false;

    for (final command in const ['xdg-open', 'chromium', 'chromium-browser',
      'google-chrome', 'firefox', 'epiphany-browser']) {
      try {
        if (command == 'xdg-open') {
          final result = await Process.run(
            command,
            [url],
          ).timeout(const Duration(seconds: 5));
          if (result.exitCode == 0) return true;
          continue;
        }
        await Process.start(
          command,
          [url],
          mode: ProcessStartMode.detached,
        );
        return true;
      } on ProcessException {
        continue;
      } on TimeoutException {
        return true;
      }
    }
    return false;
  }
}
