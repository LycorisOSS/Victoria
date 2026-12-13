//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'dart:io';

import 'package:daqiao_gui/services/daemon_client.dart';
import 'package:daqiao_gui/services/daemon_config.dart';
import 'package:daqiao_gui/widgets/setup_wizard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('default_provider normalizes ollama alias to local', () {
    final lower = parseAssistantConfigLines([
      '[brain]',
      'default_provider = "ollama"',
    ]);
    expect(lower.llmProvider, 'local');

    final spacedUpper = parseAssistantConfigLines([
      '[ brain ]',
      'default_provider = "  OLLAMA  "',
    ]);
    expect(spacedUpper.llmProvider, 'local');
  });

  test(
    'Assistant config parses geminiModel, openaiBaseUrl, ollamaApiKey, spaced headers, and unicode escapes',
    () {
      final defaults = parseAssistantConfigLines(const []);
      expect(defaults.geminiModel, 'gemini-flash-latest');
      expect(defaults.openaiBaseUrl, 'https://api.openai.com/v1');
      expect(defaults.hasOllamaApiKey, isFalse);

      final parsed = parseAssistantConfigLines([
        '[ user ]',
        r'name = "Caf\u00e9 \u4e2d"',
        '[ providers.gemini ]',
        'api_key = "gem-key"',
        'model = "gemini-2.5-flash"',
        '[ providers . openai ]',
        'api_key = "sk-custom"',
        'base_url = "https://proxy.example.com/v1"',
        'model = "gpt-4.1-mini"',
        '[ providers.ollama ]',
        'base_url = "http://192.168.1.50:11434/v1"',
        'model = "qwen2.5:3b"',
        'api_key = "lan-secret"',
      ]);

      expect(parsed.userName, 'Café 中');
      expect(parsed.hasGeminiApiKey, isTrue);
      expect(parsed.geminiModel, 'gemini-2.5-flash');
      expect(parsed.openaiBaseUrl, 'https://proxy.example.com/v1');
      expect(parsed.openaiModel, 'gpt-4.1-mini');
      expect(parsed.ollamaEndpoint, 'http://192.168.1.50:11434/v1');
      expect(parsed.ollamaModel, 'qwen2.5:3b');
      expect(parsed.hasOllamaApiKey, isTrue);
    },
  );

  test(
    'buildConfigUpdatePayload serializes new keys and distinguishes empty string from null',
    () {
      final payload = DaemonService.buildConfigUpdatePayload(
        llmProvider: 'local',
        geminiApiKey: '',
        geminiModel: 'gemini-flash-latest',
        openaiApiKey: null,
        openaiBaseUrl: 'https://api.openai.com/v1',
        groqApiKey: '',
        ollamaApiKey: 'lan-token',
      );

      expect(payload['type'], 'config_update');
      expect(payload['llm_provider'], 'local');
      expect(payload.containsKey('gemini_api_key'), isTrue);
      expect(payload['gemini_api_key'], '');
      expect(payload['gemini_model'], 'gemini-flash-latest');
      expect(payload.containsKey('openai_api_key'), isFalse);
      expect(payload['openai_base_url'], 'https://api.openai.com/v1');
      expect(payload['groq_api_key'], '');
      expect(payload['ollama_api_key'], 'lan-token');
    },
  );

  testWidgets(
    'AI Engine settings renders Gemini model, OpenAI base URL, Google OAuth status, and Clear action without overflow at 800x480 and 480x320',
    (WidgetTester tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('daqiao_gui_test_');
      final configFile = File('${tmpDir.path}/daqiao.toml');
      configFile.writeAsStringSync('''
[user]
name = "Alex"

[brain]
default_provider = "gemini"

[providers.gemini]
api_key = "gem-secret"
model = "gemini-flash-latest"

[google]
client_id = "client-123"
refresh_token = "refresh-xyz"

[providers.openai]
api_key = "sk-test"
base_url = "https://custom.openai.local/v1"
model = "gpt-4o-mini"

[providers.ollama]
base_url = "http://192.168.1.10:11434/v1"
model = "qwen2.5:1.5b"
api_key = "lan-key"
''');

      final prevConfigPath = activeConfigPath;
      activeConfigPath = configFile.path;
      clearDaemonConfigCache();
      addTearDown(() {
        activeConfigPath = prevConfigPath;
        clearDaemonConfigCache();
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      });

      for (final size in [const Size(800, 480), const Size(480, 320)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        final svc = _RecordingDaemonService();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SetupWizardWidget(
                key: ValueKey(size),
                daemonService: svc,
                settingsMode: true,
                onFinish: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.scrollUntilVisible(
          find.text('AI Engine'),
          150,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.ensureVisible(find.text('AI Engine'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('AI Engine'));
        await tester.pumpAndSettle();

        expect(find.text('Gemini model'), findsOneWidget);
        expect(find.text('gemini-flash-latest'), findsOneWidget);
        expect(find.text('Google OAuth linked'), findsOneWidget);
        expect(find.text('Clear'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('OpenAI'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('OpenAI'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('OpenAI base URL'));
        await tester.pumpAndSettle();
        expect(find.text('OpenAI base URL'), findsOneWidget);
        expect(find.text('https://custom.openai.local/v1'), findsOneWidget);
        expect(tester.takeException(), isNull);

        await tester.ensureVisible(find.text('Ollama'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Ollama'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Ollama API Key (optional)'),
          150,
          scrollable: find.byType(Scrollable).last,
        );
        expect(find.text('Ollama API Key (optional)'), findsOneWidget);
        expect(tester.takeException(), isNull);

        svc.dispose();
      }
    },
  );

  testWidgets(
    'Clear key sends empty string on save and Google OAuth aborts on timeout',
    (WidgetTester tester) async {
      final tmpDir = Directory.systemTemp.createTempSync('daqiao_gui_clear_');
      final configFile = File('${tmpDir.path}/daqiao.toml');
      configFile.writeAsStringSync('''
[user]
name = "Alex"

[brain]
default_provider = "gemini"

[providers.gemini]
api_key = "gem-secret"
model = "gemini-flash-latest"

[google]
client_id = "client-123"
''');

      final prevConfigPath = activeConfigPath;
      activeConfigPath = configFile.path;
      clearDaemonConfigCache();
      addTearDown(() {
        activeConfigPath = prevConfigPath;
        clearDaemonConfigCache();
        if (tmpDir.existsSync()) {
          tmpDir.deleteSync(recursive: true);
        }
      });

      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final svc = _RecordingDaemonService();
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
      await tester.pumpAndSettle();

      await tester.tap(find.text('AI Engine'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Will be cleared on save'), findsOneWidget);

      await tester.tap(find.text('Save'));
      await tester.pump();
      expect(svc.lastConfigUpdate, isNotNull);
      expect(svc.lastConfigUpdate!['gemini_api_key'], '');
      expect(svc.lastConfigUpdate!['gemini_model'], 'gemini-flash-latest');

      // Simulate brain saving updated config and reloading saved settings.
      configFile.writeAsStringSync('''
[user]
name = "Alex"

[brain]
default_provider = "local"

[providers.gemini]
api_key = ""
model = "gemini-flash-latest"

[google]
client_id = "client-123"
''');
      svc.responses.add({'success': true, 'message': 'Saved.'});
      await tester.pumpAndSettle();

      // Clear earlier save SnackBars so the OAuth timeout SnackBar displays immediately.
      ScaffoldMessenger.of(
        tester.element(find.byType(SetupWizardWidget)),
      ).clearSnackBars();
      await tester.pumpAndSettle();

      // Switch back to Gemini and verify OAuth timeout does not call startOAuth.
      await tester.tap(find.text('Google Gemini'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Sign in with Google'),
        150,
        scrollable: find.byType(Scrollable).last,
      );
      await tester.tap(find.text('Sign in with Google'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();

      expect(svc.startedOAuthProviders, isEmpty);
      expect(
        find.text('Timed out saving Google OAuth credentials.'),
        findsOneWidget,
      );

      svc.dispose();
    },
  );
}

class _RecordingDaemonService extends DaemonService {
  _RecordingDaemonService() : super(simulate: true, initialLanguage: 'en-US');

  final responses = StreamController<Map<String, dynamic>>.broadcast();
  Map<String, dynamic>? lastConfigUpdate;
  final List<String> startedOAuthProviders = [];

  @override
  bool get isConnected => true;

  @override
  Stream<Map<String, dynamic>> get configResponses => responses.stream;

  @override
  void updateConfig({
    String? userName,
    String? wakePhrase,
    String? language,
    String? llmProvider,
    String? geminiApiKey,
    String? geminiModel,
    String? googleClientId,
    String? googleClientSecret,
    String? openaiApiKey,
    String? openaiBaseUrl,
    String? openaiModel,
    String? groqApiKey,
    String? groqModel,
    String? ollamaEndpoint,
    String? ollamaModel,
    String? ollamaApiKey,
    String? smarthomeProvider,
    String? haUrl,
    String? haToken,
    String? spotifySoloistApiKey,
    String? spotifyClientId,
    String? spotifyClientSecret,
    String? spotifyRefreshToken,
    bool? webhostEnabled,
    int? webhostPort,
    bool? webhostSftpEnabled,
    bool? webhostDeveloperSshEnabled,
    String? webhostSshPublicKey,
    bool? nasEnabled,
    String? nasShareName,
    bool? nasReadOnly,
    bool? nasGuestOk,
    String? nasUsername,
    String? nasPassword,
    bool? kodiEnabled,
    String? audioPlaybackDevice,
  }) {
    lastConfigUpdate = DaemonService.buildConfigUpdatePayload(
      userName: userName,
      wakePhrase: wakePhrase,
      language: language,
      llmProvider: llmProvider,
      geminiApiKey: geminiApiKey,
      geminiModel: geminiModel,
      googleClientId: googleClientId,
      googleClientSecret: googleClientSecret,
      openaiApiKey: openaiApiKey,
      openaiBaseUrl: openaiBaseUrl,
      openaiModel: openaiModel,
      groqApiKey: groqApiKey,
      groqModel: groqModel,
      ollamaEndpoint: ollamaEndpoint,
      ollamaModel: ollamaModel,
      ollamaApiKey: ollamaApiKey,
      smarthomeProvider: smarthomeProvider,
      haUrl: haUrl,
      haToken: haToken,
      spotifySoloistApiKey: spotifySoloistApiKey,
      spotifyClientId: spotifyClientId,
      spotifyClientSecret: spotifyClientSecret,
      spotifyRefreshToken: spotifyRefreshToken,
      webhostEnabled: webhostEnabled,
      webhostPort: webhostPort,
      webhostSftpEnabled: webhostSftpEnabled,
      webhostDeveloperSshEnabled: webhostDeveloperSshEnabled,
      webhostSshPublicKey: webhostSshPublicKey,
      nasEnabled: nasEnabled,
      nasShareName: nasShareName,
      nasReadOnly: nasReadOnly,
      nasGuestOk: nasGuestOk,
      nasUsername: nasUsername,
      nasPassword: nasPassword,
      kodiEnabled: kodiEnabled,
      audioPlaybackDevice: audioPlaybackDevice,
    );
  }

  @override
  void startOAuth(String provider) {
    startedOAuthProviders.add(provider);
  }

  @override
  void dispose() {
    responses.close();
    super.dispose();
  }
}
