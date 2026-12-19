//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:daqiao_gui/models/assistant_state.dart';
import 'package:daqiao_gui/services/daemon_client.dart';
import 'package:daqiao_gui/theme.dart';
import 'package:daqiao_gui/widgets/assistant_overlay.dart';
import 'package:daqiao_gui/widgets/virtual_keyboard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'AssistantOverlayHost shows top bar over active app, expands to dark chat, and types with virtual keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(800, 480);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final service = DaemonService(simulate: true, initialLanguage: 'en-US');
      addTearDown(service.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: DaqiaoTheme.dark(),
          home: AssistantOverlayHost(
            daemonService: service,
            child: const Scaffold(body: Center(child: Text('Underlying App'))),
          ),
        ),
      );

      // Idle: underlying app is visible, no top bar.
      expect(find.text('Underlying App'), findsOneWidget);
      expect(find.text('Listening...'), findsNothing);

      // Listening with live partial transcript floats on top without closing app.
      service.startListening();
      await tester.pump();
      await tester.pump();
      expect(find.text('Underlying App'), findsOneWidget);
      expect(find.text('Listening...'), findsOneWidget);

      service.onMessage(
        '{"type":"partial_transcript","text":"what is the weather"}',
      );
      await tester.pump();
      await tester.pump();
      expect(find.text('what is the weather'), findsOneWidget);

      // Tap Expand -> full-screen dark ChatGPT-style chat opens.
      await tester.tap(find.byTooltip('Expand chat'));
      await tester.pump();
      expect(find.text('Daqiao'), findsOneWidget);
      expect(find.byType(TextField), findsOneWidget);

      // Open built-in virtual keyboard, type "hi", and submit.
      await tester.tap(find.byTooltip('Show keyboard'));
      await tester.pump();
      expect(find.byType(VirtualKeyboard), findsOneWidget);

      await tester.tap(find.text('h'));
      await tester.tap(find.text('i'));
      await tester.pump();
      expect(find.text('hi'), findsOneWidget);

      await tester.tap(find.byTooltip('Send'));
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();
      expect(find.text('Simulated reply to: hi'), findsOneWidget);

      // Close returns cleanly to underlying app.
      await tester.tap(find.byTooltip('Close'));
      await tester.pump();
      expect(find.text('Underlying App'), findsOneWidget);
    },
  );

  testWidgets('Expanded chat and virtual keyboard fit 480x480 without overflow',
      (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final service = DaemonService(simulate: true, initialLanguage: 'en-US');
    addTearDown(service.dispose);

    await tester.pumpWidget(
      MaterialApp(
        theme: DaqiaoTheme.dark(),
        home: AssistantOverlayHost(
          daemonService: service,
          child: const Scaffold(body: Center(child: Text('App'))),
        ),
      ),
    );

    // Two turns trigger auto-expand into full-screen chat.
    service.simulateState(
      AssistantState.speaking,
      query: 'first question',
      response: 'first reply',
    );
    await tester.pump();
    await tester.pump();
    service.simulateState(
      AssistantState.speaking,
      query: 'second question',
      response: 'second reply',
    );
    await tester.pump();
    await tester.pump();

    expect(find.text('Daqiao'), findsOneWidget);
    expect(find.text('first reply'), findsOneWidget);
    expect(find.text('second reply'), findsOneWidget);

    await tester.tap(find.byTooltip('Show keyboard'));
    await tester.pump();
    expect(find.byType(VirtualKeyboard), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
