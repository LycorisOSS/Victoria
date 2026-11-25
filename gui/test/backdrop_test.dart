//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter_test/flutter_test.dart';

import 'package:daqiao_gui/services/backdrop_service.dart';

void main() {
  test('parseBackdropHtml extracts googleusercontent URLs and bounds size', () {
    const sample = '''
      <script>
        var data = JSON.parse('["https:\\/\\/lh3.googleusercontent.com\\/abc123=s1920","https:\\/\\/lh5.googleusercontent.com\\/xyz789"]');
      </script>
    ''';

    final photos = BackdropService.parseBackdropHtml(sample);
    expect(photos.length, 2);
    expect(
      photos[0].url,
      'https://lh3.googleusercontent.com/abc123=w1024-h600-no',
    );
    expect(photos[1].url, 'https://lh5.googleusercontent.com/xyz789');
  });

  test('backdropModeFromString maps known values and falls back to froggy', () {
    expect(backdropModeFromString('google_backdrop'), BackdropMode.googleBackdrop);
    expect(backdropModeFromString('minimal_dark'), BackdropMode.minimalDark);
    expect(backdropModeFromString('unknown'), BackdropMode.froggy);
  });
}
