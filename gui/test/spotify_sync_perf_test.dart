//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:convert';

import 'package:victoria_gui/models/assistant_state.dart';
import 'package:victoria_gui/services/daemon_client.dart';
import 'package:victoria_gui/widgets/spotify.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'Now Playing ignores bogus 0:00 progress reset for same playing track',
    (WidgetTester tester) async {
      final service = DaemonService(simulate: true);
      addTearDown(service.dispose);

      service.currentMedia = MediaState(
        isConfigured: true,
        isPlaying: true,
        title: 'Midnight City',
        artist: 'M83',
        album: 'Hurry Up',
        trackId: 'trk_1',
        progressMs: 75000,
        durationMs: 240000,
        deviceName: 'My PC',
        receivedAt: DateTime.now(),
      );

      await tester.binding.setSurfaceSize(const Size(1024, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: SpotifyActivity(daemonService: service, startInPlayer: true),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('1:15'), findsOneWidget);

      // Simulate a daemon poll returning progress_ms: 0 for the same playing track.
      service.onMessage(
        jsonEncode({
          'type': 'media_status',
          'is_configured': true,
          'is_playing': true,
          'progress_ms': 0,
          'volume_percent': 60,
          'device_name': 'My PC',
          'current_track': {
            'id': 'trk_1',
            'title': 'Midnight City',
            'artist': 'M83',
            'album': 'Hurry Up',
            'duration_ms': 240000,
          },
        }),
      );
      await tester.pump(const Duration(milliseconds: 50));

      // Progress must stay around 1:15, not snap back to 0:00.
      expect(find.text('0:00'), findsNothing);
      expect(find.text('Midnight City'), findsWidgets);
    },
  );

  testWidgets(
    'Now Playing uses zero ShaderMask, ImageFiltered, or AnimatedOpacity',
    (WidgetTester tester) async {
      final service = DaemonService(simulate: true);
      addTearDown(service.dispose);

      service.currentMedia = MediaState(
        isConfigured: true,
        isPlaying: true,
        title: 'Starlight',
        artist: 'Muse',
        album: 'Black Holes',
        trackId: 'trk_2',
        progressMs: 30000,
        durationMs: 200000,
        deviceName: 'Victoria Speaker',
        receivedAt: DateTime.now(),
      );

      await tester.binding.setSurfaceSize(const Size(1024, 600));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: SpotifyActivity(daemonService: service, startInPlayer: true),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byType(AnimatedOpacity), findsNothing);
    },
  );

  testWidgets(
    'Now Playing fits 1080p at 360dpi (853x480) and 420dpi (731x411) without overflow',
    (WidgetTester tester) async {
      final service = DaemonService(simulate: true);
      addTearDown(service.dispose);
      service.currentMedia = MediaState(
        isConfigured: true,
        isPlaying: true,
        title: 'A Very Long Track Name For DPI Testing',
        artist: 'Artist One, Artist Two',
        album: 'Album Name',
        trackId: 'trk_dpi',
        progressMs: 42000,
        durationMs: 210000,
        deviceName: 'Victoria',
        receivedAt: DateTime.now(),
      );

      for (final size in const [Size(853, 480), Size(731, 411)]) {
        await tester.binding.setSurfaceSize(size);
        await tester.pumpWidget(
          MaterialApp(
            home: SpotifyActivity(daemonService: service, startInPlayer: true),
          ),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.takeException(), isNull);
        expect(
          find.text('A Very Long Track Name For DPI Testing'),
          findsWidgets,
        );
      }
      await tester.binding.setSurfaceSize(null);
    },
  );
}
