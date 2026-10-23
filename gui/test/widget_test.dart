//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daqiao_gui/models/assistant_state.dart';
import 'package:daqiao_gui/models/weather_data.dart';
import 'package:daqiao_gui/services/daemon_client.dart';
import 'package:daqiao_gui/services/froggy_catalog.dart';
import 'package:daqiao_gui/widgets/glowing_border.dart';
import 'package:daqiao_gui/widgets/setup_wizard.dart';

void main() {
  testWidgets('GlowingAssistantBorder renders child widget', (WidgetTester tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: GlowingAssistantBorder(
            state: AssistantState.idle,
            child: Text('Test Assistant'),
          ),
        ),
      ),
    );

    expect(find.text('Test Assistant'), findsOneWidget);
  });

  testWidgets('SetupWizardWidget navigates through steps', (WidgetTester tester) async {
    final daemonService = DaemonService();
    bool finished = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SetupWizardWidget(
            daemonService: daemonService,
            onFinish: () => finished = true,
          ),
        ),
      ),
    );

    // Initial step: Language selection
    expect(find.text('Select Assistant Language'), findsOneWidget);
    expect(find.text('Tiếng Việt'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);

    // Step to audio calibration
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Audio Hardware Calibration'), findsOneWidget);

    // Step to engine
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('AI Assistant Engine'), findsOneWidget);

    // Step to services
    await tester.tap(find.text('Next'));
    await tester.pumpAndSettle();
    expect(find.text('Integrations & Providers'), findsOneWidget);

    // Finish wizard
    await tester.tap(find.text('Finish'));
    await tester.pumpAndSettle();
    expect(finished, isTrue);

    daemonService.dispose();
  });

  test('FroggyCatalog resolves valid landscape and animation assets', () {
    final assets = FroggyCatalog.resolve(
      scene: 'fields',
      dayPart: DayPart.morning,
      condition: WeatherCondition.sunny,
    );

    expect(assets.background, 'assets/froggy/fields_morning_sunny_bg.webp');
    expect(assets.frog, 'assets/froggy/fields_morning_sunny_frog.flr');
  });

  test('WeatherData dayPart calculation reflects time of day', () {
    final morning = dayPartFor(DateTime(2026, 10, 23, 7, 30), null, null);
    expect(morning, DayPart.morning);

    final day = dayPartFor(DateTime(2026, 10, 23, 14, 0), null, null);
    expect(day, DayPart.day);

    final sunset = dayPartFor(DateTime(2026, 10, 23, 18, 0), null, null);
    expect(sunset, DayPart.sunset);

    final night = dayPartFor(DateTime(2026, 10, 23, 23, 0), null, null);
    expect(night, DayPart.night);
  });
}
