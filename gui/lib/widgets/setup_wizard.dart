//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';
import 'package:flutter/material.dart';

import '../services/daemon_client.dart';

class SetupWizardWidget extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback onFinish;
  final VoidCallback? onCancel;

  const SetupWizardWidget({
    super.key,
    required this.daemonService,
    required this.onFinish,
    this.onCancel,
  });

  @override
  State<SetupWizardWidget> createState() => _SetupWizardWidgetState();
}

class _SetupWizardWidgetState extends State<SetupWizardWidget>
    with SingleTickerProviderStateMixin {
  int _currentStep = 0;
  static const int _totalSteps = 4;

  late String _selectedLanguage;
  String _selectedEngine = 'gemini';
  String _selectedSmartHome = 'homeassistant';
  bool _enableSpotify = true;

  bool _isTestingSpeaker = false;
  Timer? _speakerTestTimer;
  late AnimationController _vuController;

  final _nameController = TextEditingController();
  final _geminiKeyController = TextEditingController();
  final _ollamaHostController =
      TextEditingController(text: 'http://localhost:11434/v1');
  final _ollamaModelController = TextEditingController(text: 'llama3.2');
  final _openaiKeyController = TextEditingController();
  final _openaiModelController = TextEditingController(text: 'gpt-4o-mini');
  final _haUrlController =
      TextEditingController(text: 'http://localhost:8123');
  final _haTokenController = TextEditingController();
  final _spotifyClientIdController = TextEditingController();
  final _spotifyClientSecretController = TextEditingController();
  final _spotifyRefreshTokenController = TextEditingController();

  Map<String, dynamic>? _oauthPromptData;
  String? _oauthSuccessMessage;
  Timer? _oauthSuccessTimer;

  StreamSubscription<Map<String, dynamic>>? _oauthPromptSub;
  StreamSubscription<String>? _oauthSuccessSub;

  static const _googleBlue = Color(0xFF4285F4);
  static const _googleRed = Color(0xFFEA4335);
  static const _googleYellow = Color(0xFFFBBC05);
  static const _googleGreen = Color(0xFF34A853);

  @override
  void initState() {
    super.initState();
    _selectedLanguage = widget.daemonService.language;
    _nameController.text = widget.daemonService.userName ?? '';
    _vuController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);

    _oauthPromptSub = widget.daemonService.oauthPrompts.listen((prompt) {
      if (mounted) {
        setState(() {
          _oauthPromptData = prompt;
        });
      }
    });

    _oauthSuccessSub = widget.daemonService.oauthSuccesses.listen((provider) {
      if (mounted) {
        setState(() {
          _oauthPromptData = null;
          _oauthSuccessMessage = 'Authorized $provider successfully!';
        });
        _oauthSuccessTimer?.cancel();
        _oauthSuccessTimer = Timer(const Duration(seconds: 2), () {
          if (mounted) {
            setState(() => _oauthSuccessMessage = null);
          }
        });
      }
    });
  }

  @override
  void dispose() {
    _speakerTestTimer?.cancel();
    _oauthSuccessTimer?.cancel();
    _oauthPromptSub?.cancel();
    _oauthSuccessSub?.cancel();
    _vuController.dispose();

    _nameController.dispose();
    _geminiKeyController.dispose();
    _ollamaHostController.dispose();
    _ollamaModelController.dispose();
    _openaiKeyController.dispose();
    _openaiModelController.dispose();
    _haUrlController.dispose();
    _haTokenController.dispose();
    _spotifyClientIdController.dispose();
    _spotifyClientSecretController.dispose();
    _spotifyRefreshTokenController.dispose();

    super.dispose();
  }

  void _nextStep() {
    if (_currentStep < _totalSteps - 1) {
      setState(() => _currentStep++);
    } else {
      widget.daemonService.updateConfig(
        userName: _nameController.text.trim().isNotEmpty
            ? _nameController.text.trim()
            : null,
        language: _selectedLanguage,
        llmProvider: _selectedEngine,
        geminiApiKey: _geminiKeyController.text.trim().isNotEmpty
            ? _geminiKeyController.text.trim()
            : null,
        openaiApiKey: _openaiKeyController.text.trim().isNotEmpty
            ? _openaiKeyController.text.trim()
            : null,
        openaiModel: _openaiModelController.text.trim().isNotEmpty
            ? _openaiModelController.text.trim()
            : null,
        ollamaEndpoint: _ollamaHostController.text.trim().isNotEmpty
            ? _ollamaHostController.text.trim()
            : null,
        ollamaModel: _ollamaModelController.text.trim().isNotEmpty
            ? _ollamaModelController.text.trim()
            : null,
        smarthomeProvider: _selectedSmartHome,
        haUrl: _haUrlController.text.trim().isNotEmpty
            ? _haUrlController.text.trim()
            : null,
        haToken: _haTokenController.text.trim().isNotEmpty
            ? _haTokenController.text.trim()
            : null,
        spotifyClientId: _spotifyClientIdController.text.trim().isNotEmpty
            ? _spotifyClientIdController.text.trim()
            : null,
        spotifyClientSecret:
            _spotifyClientSecretController.text.trim().isNotEmpty
                ? _spotifyClientSecretController.text.trim()
                : null,
        spotifyRefreshToken:
            _spotifyRefreshTokenController.text.trim().isNotEmpty
                ? _spotifyRefreshTokenController.text.trim()
                : null,
      );
      widget.daemonService.setLanguage(_selectedLanguage);
      widget.onFinish();
    }
  }

  void _prevStep() {
    if (_currentStep > 0) {
      setState(() => _currentStep--);
    } else if (widget.onCancel != null) {
      widget.onCancel!();
    }
  }

  void _testSpeaker() {
    setState(() => _isTestingSpeaker = true);
    _speakerTestTimer?.cancel();
    _speakerTestTimer = Timer(const Duration(milliseconds: 1500), () {
      if (mounted) {
        setState(() => _isTestingSpeaker = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF121212),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.white.withOpacity(0.12)),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Stack(
        children: [
          Column(
            children: [
              _buildHeader(),
              const SizedBox(height: 12),
              Expanded(child: _buildCurrentStepContent()),
              const SizedBox(height: 12),
              _buildFooterNavigation(),
            ],
          ),
          if (_oauthPromptData != null) _buildOAuthOverlay(),
          if (_oauthSuccessMessage != null) _buildSuccessBanner(),
        ],
      ),
    );
  }

  Widget _buildOAuthOverlay() {
    final verificationUrl =
        _oauthPromptData!['verification_url'] as String? ??
            'https://www.google.com/device';
    final userCode = _oauthPromptData!['user_code'] as String? ?? '----';

    return Positioned.fill(
      child: Container(
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.92),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: _googleBlue.withOpacity(0.5)),
        ),
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.qr_code_2, size: 44, color: _googleBlue),
            const SizedBox(height: 8),
            const Text(
              'Sign In with Google Account',
              style: TextStyle(
                color: Colors.white,
                fontSize: 15,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Visit $verificationUrl\non your phone or computer and enter code:',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withOpacity(0.7),
                fontSize: 11,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              decoration: BoxDecoration(
                color: _googleBlue.withOpacity(0.2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _googleBlue),
              ),
              child: Text(
                userCode,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 3,
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(_googleBlue),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  'Waiting for authorization...',
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.5),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextButton(
              onPressed: () => setState(() => _oauthPromptData = null),
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.white54, fontSize: 11),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuccessBanner() {
    return Positioned(
      top: 10,
      left: 10,
      right: 10,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: _googleGreen,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.check_circle, size: 16, color: Colors.white),
            const SizedBox(width: 8),
            Text(
              _oauthSuccessMessage!,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          children: [
            const Icon(Icons.auto_fix_high, size: 16, color: _googleBlue),
            const SizedBox(width: 8),
            Text(
              'Setup Wizard (${_currentStep + 1}/$_totalSteps)',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
        Row(
          children: const [
            CircleAvatar(radius: 3, backgroundColor: _googleBlue),
            SizedBox(width: 4),
            CircleAvatar(radius: 3, backgroundColor: _googleRed),
            SizedBox(width: 4),
            CircleAvatar(radius: 3, backgroundColor: _googleYellow),
            SizedBox(width: 4),
            CircleAvatar(radius: 3, backgroundColor: _googleGreen),
          ],
        ),
      ],
    );
  }

  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case 0:
        return _buildLanguageStep();
      case 1:
        return _buildAudioCalibrationStep();
      case 2:
        return _buildEngineStep();
      case 3:
        return _buildServicesStep();
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildLanguageStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Choose Assistant Language',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Sets default speech recognition & voice synthesis model.',
          style: TextStyle(
            color: Colors.white.withOpacity(0.5),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _selectionCard(
                  title: 'Tiếng Việt',
                  subtitle: 'Giọng đọc tự nhiên\nHỗ trợ ngữ cảnh Việt Nam',
                  selected: _selectedLanguage.startsWith('vi'),
                  icon: Icons.language,
                  accentColor: _googleRed,
                  onTap: () => setState(() => _selectedLanguage = 'vi-VN'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _selectionCard(
                  title: 'English',
                  subtitle: 'Natural US voice\nGlobal speech corpus',
                  selected: _selectedLanguage.startsWith('en'),
                  icon: Icons.public,
                  accentColor: _googleBlue,
                  onTap: () => setState(() => _selectedLanguage = 'en-US'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        _buildInputField(
          controller: _nameController,
          label: _selectedLanguage.startsWith('vi') ? 'Tên của bạn' : 'Your Name',
          hint: _selectedLanguage.startsWith('vi')
              ? 'Nhập tên của bạn'
              : 'Enter your name',
        ),
      ],
    );
  }

  Widget _buildAudioCalibrationStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Audio Calibration',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Check microphone input level and test speaker playback.',
          style: TextStyle(
            color: Colors.white.withOpacity(0.5),
            fontSize: 12,
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.mic_none,
                          size: 18,
                          color: _googleGreen,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Microphone Level',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          'Live VU',
                          style: TextStyle(
                            color: Colors.white.withOpacity(0.4),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AnimatedBuilder(
                      animation: _vuController,
                      builder: (context, _) {
                        final val = (_vuController.value * 0.7) + 0.15;
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: val,
                            minHeight: 8,
                            backgroundColor: Colors.white12,
                            valueColor:
                                const AlwaysStoppedAnimation<Color>(_googleGreen),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              InkWell(
                onTap: _testSpeaker,
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.volume_up_outlined,
                        size: 18,
                        color: _googleBlue,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _isTestingSpeaker
                            ? 'Playing chime...'
                            : 'Test Speaker Chime',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                        ),
                      ),
                      const Spacer(),
                      if (_isTestingSpeaker)
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            valueColor:
                                AlwaysStoppedAnimation<Color>(_googleBlue),
                          ),
                        )
                      else
                        const Icon(
                          Icons.play_arrow,
                          size: 16,
                          color: Colors.white38,
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildEngineStep() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'AI Assistant Engine',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Select and configure speech processing and LLM reasoning provider.',
            style: TextStyle(
              color: Colors.white.withOpacity(0.5),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _engineChip('gemini', 'Google Gemini', Icons.auto_awesome),
              const SizedBox(width: 8),
              _engineChip('local', 'Ollama (Local)', Icons.memory),
              const SizedBox(width: 8),
              _engineChip('openai', 'OpenAI', Icons.hub_outlined),
            ],
          ),
          const SizedBox(height: 12),
          if (_selectedEngine == 'gemini') ...[
            InkWell(
              onTap: () => widget.daemonService.startOAuth('google'),
              borderRadius: BorderRadius.circular(12),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  color: _googleBlue.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: _googleBlue.withOpacity(0.5)),
                ),
                child: Row(
                  children: const [
                    Icon(Icons.login, size: 18, color: _googleBlue),
                    SizedBox(width: 10),
                    Text(
                      'Sign In with Google Account (Device Code)',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Spacer(),
                    Icon(Icons.chevron_right, size: 16, color: Colors.white54),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _geminiKeyController,
              label: 'Or Enter Gemini API Key (AIzaSy...)',
              hint: 'Optional if using Google Sign-In',
              obscureText: true,
            ),
          ] else if (_selectedEngine == 'local') ...[
            _buildInputField(
              controller: _ollamaHostController,
              label: 'Ollama Endpoint',
              hint: 'http://localhost:11434/v1',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _ollamaModelController,
              label: 'Ollama Model',
              hint: 'llama3.2, qwen2.5, mistral',
            ),
          ] else if (_selectedEngine == 'openai') ...[
            _buildInputField(
              controller: _openaiKeyController,
              label: 'OpenAI API Key (sk-...)',
              obscureText: true,
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _openaiModelController,
              label: 'Model Name',
              hint: 'gpt-4o-mini',
            ),
          ],
        ],
      ),
    );
  }

  Widget _engineChip(String value, String label, IconData icon) {
    final selected = _selectedEngine == value;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _selectedEngine = value),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected
                ? _googleBlue.withOpacity(0.2)
                : Colors.white.withOpacity(0.04),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? _googleBlue : Colors.white12,
            ),
          ),
          child: Column(
            children: [
              Icon(icon,
                  size: 16, color: selected ? _googleBlue : Colors.white54),
              const SizedBox(height: 4),
              Text(
                label,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: selected ? Colors.white : Colors.white70,
                  fontSize: 11,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildServicesStep() {
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Media',
            style: TextStyle(
              color: Colors.white,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Configure dynamic provider connections without editing files.',
            style: TextStyle(
              color: Colors.white.withOpacity(0.5),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Row(
              children: [
                const Icon(Icons.home_outlined,
                    size: 16, color: _googleYellow),
                const SizedBox(width: 8),
                const Text(
                  'Smart Home',
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
                const Spacer(),
                DropdownButton<String>(
                  value: _selectedSmartHome,
                  dropdownColor: const Color(0xFF1E1E1E),
                  underline: const SizedBox.shrink(),
                  style: const TextStyle(color: _googleBlue, fontSize: 12),
                  items: const [
                    DropdownMenuItem(
                      value: 'homeassistant',
                      child: Text('Home Assistant'),
                    ),
                    DropdownMenuItem(value: 'mqtt', child: Text('MQTT')),
                  ],
                  onChanged: (val) {
                    if (val != null) setState(() => _selectedSmartHome = val);
                  },
                ),
              ],
            ),
          ),
          if (_selectedSmartHome == 'homeassistant') ...[
            const SizedBox(height: 6),
            _buildInputField(
              controller: _haUrlController,
              label: 'Home Assistant URL',
              hint: 'http://localhost:8123',
            ),
            const SizedBox(height: 6),
            _buildInputField(
              controller: _haTokenController,
              label: 'Long-Lived Access Token',
              obscureText: true,
            ),
          ],
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.04),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.white.withOpacity(0.08)),
            ),
            child: Row(
              children: [
                const Icon(Icons.music_note_outlined,
                    size: 16, color: _googleGreen),
                const SizedBox(width: 8),
                const Text(
                  'Spotify Integration',
                  style: TextStyle(color: Colors.white, fontSize: 12),
                ),
                const Spacer(),
                Switch(
                  value: _enableSpotify,
                  activeColor: _googleGreen,
                  onChanged: (val) => setState(() => _enableSpotify = val),
                ),
              ],
            ),
          ),
          if (_enableSpotify) ...[
            const SizedBox(height: 6),
            _buildInputField(
              controller: _spotifyClientIdController,
              label: 'Spotify Client ID',
            ),
            const SizedBox(height: 6),
            _buildInputField(
              controller: _spotifyRefreshTokenController,
              label: 'User Refresh Token',
              hint: 'OAuth refresh token for playback control',
              obscureText: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildInputField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool obscureText = false,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withOpacity(0.1)),
      ),
      child: TextField(
        controller: controller,
        obscureText: obscureText,
        style: const TextStyle(color: Colors.white, fontSize: 12),
        decoration: InputDecoration(
          labelText: label,
          labelStyle:
              TextStyle(color: Colors.white.withOpacity(0.6), fontSize: 11),
          hintText: hint,
          hintStyle:
              TextStyle(color: Colors.white.withOpacity(0.25), fontSize: 11),
          border: InputBorder.none,
          isDense: true,
        ),
      ),
    );
  }

  Widget _selectionCard({
    required String title,
    required String subtitle,
    required bool selected,
    required IconData icon,
    required Color accentColor,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: selected
              ? accentColor.withOpacity(0.12)
              : Colors.white.withOpacity(0.03),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? accentColor.withOpacity(0.6) : Colors.white12,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 24,
              color: selected ? accentColor : Colors.white.withOpacity(0.5),
            ),
            const SizedBox(height: 10),
            Text(
              title,
              style: TextStyle(
                color: selected ? Colors.white : Colors.white.withOpacity(0.8),
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: TextStyle(
                color: Colors.white.withOpacity(0.4),
                fontSize: 11,
                height: 1.25,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooterNavigation() {
    final isLastStep = _currentStep == _totalSteps - 1;

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        TextButton(
          onPressed: _prevStep,
          child: Text(
            _currentStep == 0 ? 'Cancel' : 'Back',
            style: TextStyle(
              color: Colors.white.withOpacity(0.5),
              fontSize: 12,
            ),
          ),
        ),
        Row(
          children: List.generate(_totalSteps, (index) {
            final active = index == _currentStep;
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: active ? 16 : 6,
              height: 6,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(3),
                color: active ? _googleBlue : Colors.white.withOpacity(0.15),
              ),
            );
          }),
        ),
        ElevatedButton(
          onPressed: _nextStep,
          style: ElevatedButton.styleFrom(
            backgroundColor: _googleBlue,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
          child: Text(
            isLastStep ? 'Apply & Save' : 'Next',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}
