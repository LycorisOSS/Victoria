//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter_test/flutter_test.dart';
import 'package:victoria_gui/services/lyrics_service.dart';

void main() {
  test('parseLrcLines parses synced timestamps and skips empty lines', () {
    const raw = '''
[00:10.63] Na-na-na
[00:13.46]
[00:15.50] It's eight o'clock in the morning
''';
    final lines = parseLrcLines(raw);
    expect(lines.length, 2);
    expect(lines[0].timestamp, const Duration(seconds: 10, milliseconds: 630));
    expect(lines[0].text, 'Na-na-na');
    expect(lines[1].timestamp, const Duration(seconds: 15, milliseconds: 500));
    expect(lines[1].text, "It's eight o'clock in the morning");
  });

  test('activeLyricIndex tracks playback position', () {
    final lines = parseLrcLines('''
[00:10.00] Line one
[00:20.00] Line two
[00:30.00] Line three
''');
    expect(activeLyricIndex(lines, const Duration(seconds: 5)), -1);
    expect(activeLyricIndex(lines, const Duration(seconds: 12)), 0);
    expect(activeLyricIndex(lines, const Duration(seconds: 20)), 1);
    expect(activeLyricIndex(lines, const Duration(seconds: 45)), 2);
  });
}
