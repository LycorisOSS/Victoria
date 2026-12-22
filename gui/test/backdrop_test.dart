//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:victoria_gui/services/backdrop_service.dart';
import 'package:victoria_gui/widgets/album_wallpaper_view.dart';

void main() {
  test('parseBackdropHtml extracts googleusercontent URLs and bounds size', () {
    const sample = r'''
      <script>
        var data = JSON.parse('["https:\/\/ccp-lh.googleusercontent.com\/proxy\/abc123\u003dw1920-h1080-p-k-no-nd-mv","https:\/\/lh5.googleusercontent.com\/xyz789"]');
      </script>
    ''';

    final photos = BackdropService.parseBackdropHtml(sample);
    expect(photos.length, 2);
    expect(
      photos[0].url,
      'https://ccp-lh.googleusercontent.com/proxy/abc123=w1280-h720-p-k-no-nd-mv',
    );
    expect(photos[1].url, 'https://lh5.googleusercontent.com/xyz789');
  });

  test('backdropModeFromString maps known values and falls back to froggy', () {
    expect(
      backdropModeFromString('google_backdrop'),
      BackdropMode.googleBackdrop,
    );
    expect(backdropModeFromString('minimal_dark'), BackdropMode.minimalDark);
    expect(backdropModeFromString('unknown'), BackdropMode.froggy);
  });

  test('extractDominantAlbumColor picks colorful pixels over white', () {
    // 1 white pixel + 2 deep blue pixels
    final rgba = Uint8List.fromList([
      255,
      255,
      255,
      255,
      20,
      60,
      220,
      255,
      20,
      60,
      220,
      255,
    ]);
    final color = extractDominantAlbumColor(rgba);
    expect(color.b, greaterThan(color.r));
  });
}
