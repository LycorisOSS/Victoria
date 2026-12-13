//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:daqiao_gui/models/assistant_state.dart';
import 'package:daqiao_gui/models/weather_data.dart';
import 'package:daqiao_gui/services/daemon_client.dart';
import 'package:daqiao_gui/services/daemon_config.dart';
import 'package:daqiao_gui/services/display_scale.dart';
import 'package:daqiao_gui/services/froggy_catalog.dart';
import 'package:daqiao_gui/services/lyrics_service.dart';
import 'package:daqiao_gui/widgets/assistant_screen.dart';
import 'package:daqiao_gui/widgets/document_viewer.dart';
import 'package:daqiao_gui/widgets/setup_wizard.dart';
import 'package:daqiao_gui/widgets/smarthome_grid.dart';
import 'package:daqiao_gui/widgets/spotify.dart';

void main() {
  testWidgets('SetupWizardWidget navigates through steps', (
    WidgetTester tester,
  ) async {
    final daemonService = _TestDaemonService();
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

    // Initial step: Language and preferred name selection
    expect(find.text('Choose assistant language'), findsOneWidget);
    expect(find.text('Tiếng Việt'), findsOneWidget);
    expect(find.text('English'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'custom_name');

    // Step to Wi-Fi
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Wi-Fi'), findsOneWidget);

    // Step to audio calibration
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Audio calibration'), findsOneWidget);

    // Step to engine
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('AI assistant engine'), findsOneWidget);

    // Step to Voice match
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Voice match'), findsOneWidget);

    // Step to services
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Media'), findsOneWidget);

    // Step to Backdrop
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Backdrop'), findsOneWidget);

    // Save, then the finish screen completes the wizard
    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));
    daemonService.responses.add({'success': true, 'message': 'saved'});
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Setup finished. Enjoy!'), findsOneWidget);
    expect(finished, isFalse);

    await tester.tap(find.text('Finish'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(finished, isTrue);
    expect(daemonService.userName, 'custom_name');

    daemonService.dispose();
  });

  testWidgets('SetupWizard requires a name before continuing', (
    WidgetTester tester,
  ) async {
    final daemonService = _TestDaemonService();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SetupWizardWidget(
            daemonService: daemonService,
            onFinish: () {},
          ),
        ),
      ),
    );

    await tester.tap(find.text('Next'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Choose assistant language'), findsOneWidget);
    expect(find.text('Enter your name to continue.'), findsOneWidget);

    daemonService.dispose();
  });

  testWidgets('Settings mode lists sections instead of setup steps', (
    WidgetTester tester,
  ) async {
    final daemonService = _TestDaemonService();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SetupWizardWidget(
            daemonService: daemonService,
            settingsMode: true,
            onFinish: () {},
          ),
        ),
      ),
    );

    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Assistant'), findsOneWidget);
    expect(find.text('Connectivity'), findsOneWidget);
    expect(find.text('AI Engine'), findsOneWidget);
    expect(find.text('Step 1 of 6'), findsNothing);

    await tester.tap(find.text('Assistant'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Choose assistant language'), findsOneWidget);

    daemonService.dispose();
  });

  testWidgets('Settings uses two panes on a wide window', (
    WidgetTester tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    final daemonService = _TestDaemonService();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SetupWizardWidget(
            daemonService: daemonService,
            settingsMode: true,
            onFinish: () {},
          ),
        ),
      ),
    );

    // The list and the first section are both visible, with no drill-down.
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Connectivity'), findsWidgets);
    expect(find.text('Choose assistant language'), findsOneWidget);

    await tester.tap(find.text('AI Engine'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('AI assistant engine'), findsOneWidget);

    daemonService.dispose();
  });

  testWidgets(
    'SpotifyHomeWidget renders track info and triggers tap callback',
    (WidgetTester tester) async {
      final daemonService = DaemonService();
      daemonService.currentMedia = const MediaState(
        isConfigured: true,
        isPlaying: true,
        title: 'Blinding Lights',
        artist: 'The Weeknd',
      );
      bool tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SpotifyHomeWidget(
              daemonService: daemonService,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.text('Blinding Lights'), findsOneWidget);
      expect(find.text('The Weeknd'), findsOneWidget);

      await tester.tap(find.text('Blinding Lights'));
      expect(tapped, isTrue);

      daemonService.dispose();
    },
  );

  testWidgets(
    'SpotifyActivity renders Car Thing UI tabs and player controls',
    (WidgetTester tester) async {
      final daemonService = DaemonService(initialLanguage: 'en-US');
      daemonService.currentMedia = const MediaState(
        isConfigured: true,
        isPlaying: true,
        title: 'Starboy',
        artist: 'The Weeknd',
        album: 'Starboy',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SpotifyActivity(daemonService: daemonService),
          ),
        ),
      );

      expect(find.byTooltip('Home'), findsOneWidget);
      expect(find.byTooltip('Search'), findsOneWidget);
      expect(find.byTooltip('Your Library'), findsOneWidget);
      expect(find.text('Spotify session unavailable'), findsOneWidget);

      await tester.tap(find.byTooltip('Now Playing'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.text('Starboy'), findsWidgets);
      expect(find.text('The Weeknd'), findsOneWidget);

      daemonService.dispose();
    },
  );

  testWidgets('Spotify shows a configure prompt when unconfigured', (
    WidgetTester tester,
  ) async {
    final daemonService = DaemonService(initialLanguage: 'en-US');
    daemonService.connection.value = true;

    await tester.pumpWidget(
      MaterialApp(
        home: SpotifyActivity(
          daemonService: daemonService,
          onConfigure: () {},
        ),
      ),
    );

    expect(find.text('Spotify not configured'), findsOneWidget);
    expect(find.text('Configure'), findsOneWidget);

    daemonService.dispose();
  });

  test('Media progress advances while playing', () {
    final receivedAt = DateTime(2026, 1, 1, 12, 0, 0);
    final media = MediaState(
      isConfigured: true,
      isPlaying: true,
      progressMs: 1000,
      durationMs: 10000,
      receivedAt: receivedAt,
    );

    expect(media.progressAt(receivedAt.add(const Duration(seconds: 3))), 4000);
    expect(
      media.progressAt(receivedAt.add(const Duration(seconds: 30))),
      10000,
    );
  });

  test('Daemon config resolves host, port, and auth token', () {
    final settings = parseDaemonConfigLines([
      '# daemon IPC settings',
      '[daemon]',
      'host = "192.168.1.20"',
      'port = 5001',
      'auth_token = "shared-secret"',
      '',
      '[audio]',
      'auth_token = "ignored"',
      'port = 1',
    ]);

    expect(settings.host, '192.168.1.20');
    expect(settings.port, 5001);
    expect(settings.authToken, 'shared-secret');
  });

  test('Weather config resolves location and units', () {
    final settings = parseWeatherConfigLines([
      '[weather]',
      'latitude = 10.75',
      'longitude = 106.25',
      'units = "imperial"',
    ]);

    expect(settings.latitude, 10.75);
    expect(settings.longitude, 106.25);
    expect(settings.temperatureUnit, '°F');
  });

  test('Weather config keeps metric defaults', () {
    final settings = parseWeatherConfigLines(['[daemon]', 'port = 48123']);
    expect(settings.temperatureUnit, '°C');
  });

  test('Assistant config resolves saved service settings', () {
    final settings = parseAssistantConfigLines([
      '[user]',
      'name = "Alexa"',
      '[brain]',
      'default_provider = "openai"',
      '[providers.openai]',
      'api_key = "sk-test"',
      'model = "gpt-4o"',
      '[providers.groq]',
      'api_key = "gsk_test"',
      'model = "llama-test"',
      '[google]',
      'client_id = "google-client"',
      'client_secret = "google-secret"',
      'refresh_token = "google-refresh"',
      '[providers.ollama]',
      'base_url = "http://box:11434/v1"',
      'model = "qwen2.5"',
      '[smarthome]',
      'provider = "homeassistant"',
      'ha_url = "http://ha:8123"',
      'ha_token = "token"',
      '[spotify]',
      'soloist_api_key = "spak_test"',
      '[i18n]',
      'default_language = "ja"',
    ]);

    expect(settings.userName, 'Alexa');
    expect(settings.guiLanguage, 'ja-JP');
    expect(settings.llmProvider, 'openai');
    expect(settings.openaiApiKey, 'sk-test');
    expect(settings.openaiModel, 'gpt-4o');
    expect(settings.hasGroqApiKey, isTrue);
    expect(settings.groqModel, 'llama-test');
    expect(settings.googleClientId, 'google-client');
    expect(settings.hasGoogleClientSecret, isTrue);
    expect(settings.hasGoogleRefreshToken, isTrue);
    expect(settings.ollamaEndpoint, 'http://box:11434/v1');
    expect(settings.hasLocalOllamaEndpoint, isTrue);
    expect(settings.ollamaModel, 'qwen2.5');
    expect(settings.haUrl, 'http://ha:8123');
    expect(settings.hasHaToken, isTrue);
    expect(settings.spotifySoloistApiKey, 'spak_test');
    expect(settings.hasSpotifySoloistApiKey, isTrue);
  });

  test('Default Ollama endpoint does not count as configured', () {
    final settings = parseAssistantConfigLines(const []);
    expect(settings.ollamaEndpoint, isNotEmpty);
    expect(settings.hasLocalOllamaEndpoint, isFalse);
  });

  test('Assistant config falls back to speech language', () {
    final settings = parseAssistantConfigLines(['[speech]', 'language = "vi"']);

    expect(settings.guiLanguage, 'vi-VN');
    expect(settings.llmProvider, 'gemini');
    expect(settings.haUrl, 'http://localhost:8123');
  });

  test('Daemon service accepts an initial language', () {
    final service = DaemonService(initialLanguage: 'en-US');
    expect(service.language, 'en-US');
    service.dispose();
  });

  test('Display config resolves idle timeouts and voice wake', () {
    final settings = parseDisplayConfigLines([
      '[display]',
      'dim_after_seconds = 30',
      'blank_after_seconds = 0',
      'wake_on_voice = false',
    ]);

    expect(settings.dimAfterSeconds, 30);
    expect(settings.blankAfterSeconds, 0);
    expect(settings.wakeOnVoice, isFalse);
  });

  test('Wake gate hint does not enter the speaking state', () async {
    final service = DaemonService();
    final states = <AssistantState>[];
    final sub = service.events.listen((event) => states.add(event.state));

    service.onMessage(
      jsonEncode({
        'type': 'assistant_response',
        'query': 'what time is it',
        'response': 'Say "hey daqiao" first, then your question.',
        'source': 'wake_gate',
        'latency_ms': 0.0,
      }),
    );
    await pumpEventQueue();

    // A real answer would show as speaking; the hint must not.
    expect(states, [AssistantState.idle]);
    expect(service.lastResponse, contains('hey daqiao'));

    sub.cancel();
    service.dispose();
  });

  test('A normal answer still enters the speaking state', () async {
    final service = DaemonService();
    final states = <AssistantState>[];
    final sub = service.events.listen((event) => states.add(event.state));

    service.onMessage(
      jsonEncode({
        'type': 'assistant_response',
        'query': 'what time is it',
        'response': 'It is noon.',
        'source': 'llm',
        'latency_ms': 12.0,
      }),
    );
    await pumpEventQueue();

    expect(states, [AssistantState.speaking]);

    sub.cancel();
    service.dispose();
  });

  test('Display config reads the wake phrase', () {
    final settings = parseDisplayConfigLines([
      '[display]',
      'dim_after_seconds = 30',
      '[wake]',
      'phrase = "ok daqiao"',
    ]);

    expect(settings.wakePhrase, 'ok daqiao');
    expect(settings.dimAfterSeconds, 30);
  });

  test('Display config keeps the default wake phrase', () {
    expect(parseDisplayConfigLines(const []).wakePhrase, 'hey daqiao');
  });

  test('Display config keeps defaults for invalid values', () {
    final settings = parseDisplayConfigLines([
      '[display]',
      'dim_after_seconds = -5',
      'blank_after_seconds = never',
      'wake_on_voice = maybe',
    ]);

    expect(settings.dimAfterSeconds, 60);
    expect(settings.blankAfterSeconds, 180);
    expect(settings.wakeOnVoice, isTrue);
  });

  test('Daemon config keeps defaults for empty or invalid values', () {
    final settings = parseDaemonConfigLines([
      '[daemon]',
      'auth_token = ""',
      'port = invalid',
      'host = ""',
    ]);

    expect(settings.host, '127.0.0.1');
    expect(settings.port, 48123);
    expect(settings.authToken, isNull);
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

  test(
    'DaemonService simulate mode seeds devices, media, and config save',
    () async {
      final svc = DaemonService(simulate: true);
      svc.start();
      expect(svc.isConnected, isTrue);
      expect(svc.devices, isNotEmpty);
      expect(svc.currentMedia.isConfigured, isTrue);

      final respFuture = svc.configResponses.first;
      svc.updateConfig(userName: 'Tester');
      final resp = await respFuture;
      expect(resp['success'], isTrue);

      svc.setTimer(120);
      expect(svc.timers.length, 1);
      svc.cancelTimer(svc.timers.first.id);
      expect(svc.timers, isEmpty);

      svc.dispose();
    },
  );

  testWidgets('Home button on ambient screen switches to Smart Home page', (
    WidgetTester tester,
  ) async {
    final svc = DaemonService(simulate: true);
    svc.start();

    await tester.pumpWidget(
      MaterialApp(
        home: AssistantScreen(daemonService: svc, skipFirstRunSetup: true),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final homeBtn = find.byIcon(Icons.home_outlined);
    expect(homeBtn, findsOneWidget);
    await tester.tap(homeBtn);
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Living Room Light'), findsOneWidget);
    svc.dispose();
  });

  test('parseAssistantConfigLines unescapes TOML quotes and backslashes', () {
    final parsed = parseAssistantConfigLines([
      '[user]',
      r'name = "O\"Brien"',
      '[nas]',
      r'password = "p@ss\\word\"1"',
    ]);
    expect(parsed.userName, 'O"Brien');
    expect(parsed.nasPassword, r'p@ss\word"1');
  });

  testWidgets('SetupWizard renders at 800x480 and 480x320 without overflow', (
    tester,
  ) async {
    for (final size in [const Size(800, 480), const Size(480, 320)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final svc = DaemonService(simulate: true, initialLanguage: 'en-US');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SetupWizardWidget(daemonService: svc, onFinish: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      svc.dispose();
    }
  });

  test('MediaState.fromJson handles doubles and malformed current_track', () {
    final m = MediaState.fromJson({
      'is_configured': true,
      'is_playing': true,
      'progress_ms': 1234.5,
      'volume_percent': 60.0,
      'current_track': 'invalid',
    });
    expect(m.progressMs, 1234);
    expect(m.volumePercent, 60);
    expect(m.title, 'No Media Playing');
  });

  test('parseLrcLines expands multi-timestamp LRC lines', () {
    final lines = parseLrcLines('[00:12.00][01:05.00]Chorus line');
    expect(lines.length, 2);
    expect(lines[0].text, 'Chorus line');
    expect(lines[1].text, 'Chorus line');
  });

  testWidgets('SpotifyActivity fits 480x320 browse and player', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 320);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final svc = DaemonService(simulate: true, initialLanguage: 'en-US');
    for (final startInPlayer in [false, true]) {
      await tester.pumpWidget(
        MaterialApp(
          home: SpotifyActivity(
            daemonService: svc,
            startInPlayer: startInPlayer,
            onConfigure: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
    }
    svc.dispose();
  });

  testWidgets('SmartHomeGridWidget and DocumentViewerSheet fit small screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final svc = DaemonService(simulate: true, initialLanguage: 'en-US');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SmartHomeGridWidget(daemonService: svc)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);

    tester.view.physicalSize = const Size(480, 320);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: DocumentViewerSheet(daemonService: svc)),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
    svc.dispose();
  });

  testWidgets('trigger_detected cancels stale speechTimeoutTimer', (
    WidgetTester tester,
  ) async {
    final svc = DaemonService(simulate: true);
    svc.onMessage(
      '{"type":"assistant_response","query":"hi","response":"Hello there!","source":"llm"}',
    );
    expect(svc.currentState, AssistantState.speaking);

    svc.onMessage('{"type":"playback_done"}');
    expect(svc.currentState, AssistantState.idle);

    svc.onMessage('{"type":"trigger_detected"}');
    expect(svc.currentState, AssistantState.listening);

    await tester.pump(const Duration(seconds: 5));
    expect(svc.currentState, AssistantState.listening);
    await tester.pump(const Duration(seconds: 11));
    expect(svc.currentState, AssistantState.idle);

    // Raw energy_peak in phrase-gate mode must not prematurely pop listening.
    svc.onMessage(
      '{"type":"trigger_detected","trigger_type":"energy_peak","confidence":0.8}',
    );
    expect(svc.currentState, AssistantState.idle);

    // Confirmed wake_word and wake_prompt both enter listening.
    svc.onMessage(
      '{"type":"trigger_detected","trigger_type":"wake_word","confidence":0.95}',
    );
    expect(svc.currentState, AssistantState.listening);
    svc.onMessage('{"type":"utterance_rejected"}');
    expect(svc.currentState, AssistantState.idle);

    svc.onMessage(
      '{"type":"assistant_response","query":"hey daqiao","response":"Listening.","source":"wake_prompt"}',
    );
    expect(svc.currentState, AssistantState.listening);
    svc.dispose();
  });

  test('dayPartFor compares wall clock regardless of DateTime isUtc', () {
    final middayUtc = DateTime.utc(2026, 5, 1, 12, 0);
    final sunriseLocal = DateTime(2026, 5, 1, 5, 30);
    final sunsetLocal = DateTime(2026, 5, 1, 18, 15);
    expect(dayPartFor(middayUtc, sunriseLocal, sunsetLocal), DayPart.day);
  });

  test('DaemonService.dispose closes all broadcast controllers', () async {
    final svc = DaemonService(simulate: true);
    var usbDone = false;
    var docsDone = false;
    var docContentDone = false;
    var dlDone = false;
    svc.usbStorageEvents.listen((_) {}, onDone: () => usbDone = true);
    svc.documentsEvents.listen((_) {}, onDone: () => docsDone = true);
    svc.documentContentEvents.listen((_) {}, onDone: () => docContentDone = true);
    svc.downloadBinaryEvents.listen((_) {}, onDone: () => dlDone = true);

    svc.dispose();
    await Future<void>.delayed(Duration.zero);

    expect(usbDone, isTrue);
    expect(docsDone, isTrue);
    expect(docContentDone, isTrue);
    expect(dlDone, isTrue);
  });

  test('DisplayScaleConfig maps physical resolutions to Android-style DPI', () {
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(3840, 2160)),
      640,
    );
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(2560, 1440)),
      560,
    );
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(1920, 1080)),
      420,
    );
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(1280, 720)),
      320,
    );
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(1024, 600)),
      240,
    );
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(800, 480)),
      160,
    );
    expect(
      DisplayScaleConfig.recommendedDpiForPhysicalSize(const Size(480, 320)),
      160,
    );

    const scaled = DisplayScaleConfig(displayDpi: 0, displayScale: 1.15);
    expect(scaled.effectiveDpiFor(const Size(1920, 1080)), 483);

    const explicit = DisplayScaleConfig(displayDpi: 360, displayScale: 1.0);
    expect(explicit.effectiveDpiFor(const Size(1920, 1080)), 360);

    final parsed = parseDisplayConfigLines([
      '[display]',
      'display_dpi = 420',
      'display_scale = 1.15',
      'font_scale = 1.30',
    ]);
    expect(parsed.displayDpi, 420);
    expect(parsed.displayScale, closeTo(1.15, 0.001));
    expect(parsed.fontScale, closeTo(1.30, 0.001));
  });

  testWidgets('Display size settings updates DPI and font scale live', (
    WidgetTester tester,
  ) async {
    final svc = _TestDaemonService();
    final notifier = ValueNotifier(const DisplayScaleConfig());

    tester.view.physicalSize = const Size(1024, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      DisplayScaleScope(
        notifier: notifier,
        child: MaterialApp(
          home: Scaffold(
            body: SetupWizardWidget(
              daemonService: svc,
              settingsMode: true,
              onFinish: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(
      find.text('Display size'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Display size'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Preview'), findsOneWidget);
    expect(find.text('Font size'), findsOneWidget);
    expect(find.text('Base DPI level'), findsOneWidget);

    await tester.tap(find.byTooltip('Larger font size'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(notifier.value.fontScale, closeTo(1.15, 0.001));

    await tester.scrollUntilVisible(
      find.text('360 dpi'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('360 dpi'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('360 dpi'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(notifier.value.displayDpi, 360);

    await tester.scrollUntilVisible(
      find.text('Reset settings'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Reset settings'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(notifier.value.isDefault, isTrue);

    notifier.dispose();
    svc.dispose();
  });

  testWidgets('System update section checks and installs simulated OTA', (
    WidgetTester tester,
  ) async {
    final svc = _TestDaemonService();
    tester.view.physicalSize = const Size(1024, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SetupWizardWidget(
            daemonService: svc,
            settingsMode: true,
            onFinish: () {},
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    await tester.scrollUntilVisible(
      find.text('System update'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -150));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System update'));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Check for update'), findsOneWidget);
    await tester.tap(find.text('Check for update'));
    await tester.pump(const Duration(milliseconds: 350));

    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('Download and install'), findsOneWidget);

    await tester.tap(find.text('Download and install'));
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.text('Installing update'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Your device is up to date'), findsOneWidget);

    svc.dispose();
  });
}

class _TestDaemonService extends DaemonService {
  _TestDaemonService() : super(simulate: true, initialLanguage: 'en-US');

  final responses = StreamController<Map<String, dynamic>>.broadcast();

  @override
  bool get isConnected => true;

  @override
  Stream<Map<String, dynamic>> get configResponses => responses.stream;

  @override
  void dispose() {
    responses.close();
    super.dispose();
  }
}
