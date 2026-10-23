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
  String _selectedEngine = 'local';
  String _selectedSmartHome = 'mock';
  bool _enableSpotify = true;

  bool _isTestingSpeaker = false;
  Timer? _speakerTestTimer;
  late AnimationController _vuController;

  static const _googleBlue = Color(0xFF4285F4);
  static const _googleRed = Color(0xFFEA4335);
  static const _googleYellow = Color(0xFFFBBC05);
  static const _googleGreen = Color(0xFF34A853);

  @override
  void initState() {
    super.initState();
    _selectedLanguage = widget.daemonService.language;
    _vuController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _speakerTestTimer?.cancel();
    _vuController.dispose();
    super.dispose();
  }

  void _nextStep() {
    if (_currentStep < _totalSteps - 1) {
      setState(() => _currentStep++);
    } else {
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
      child: Column(
        children: [
          _buildHeader(),
          const SizedBox(height: 12),
          Expanded(child: _buildCurrentStepContent()),
          const SizedBox(height: 12),
          _buildFooterNavigation(),
        ],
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
                fontWeight: FontWeight.w500,
                letterSpacing: 0.3,
              ),
            ),
          ],
        ),
        if (widget.onCancel != null)
          GestureDetector(
            onTap: widget.onCancel,
            child: Icon(
              Icons.close,
              size: 18,
              color: Colors.white.withOpacity(0.4),
            ),
          ),
      ],
    );
  }

  Widget _buildCurrentStepContent() {
    switch (_currentStep) {
      case 0:
        return _buildLanguageStep();
      case 1:
        return _buildAudioStep();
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
          'Select Assistant Language',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Choose the primary speech recognition and voice response language.',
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
                  subtitle: 'Vietnamese (vi-VN)',
                  selected: _selectedLanguage == 'vi-VN',
                  icon: Icons.language,
                  accentColor: _googleRed,
                  onTap: () => setState(() => _selectedLanguage = 'vi-VN'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _selectionCard(
                  title: 'English',
                  subtitle: 'United States (en-US)',
                  selected: _selectedLanguage == 'en-US',
                  icon: Icons.translate,
                  accentColor: _googleBlue,
                  onTap: () => setState(() => _selectedLanguage = 'en-US'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAudioStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Audio Hardware Calibration',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Verify microphone input detection and test audio speaker output.',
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
              // Microphone VU meter simulation
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.mic, size: 16, color: _googleGreen),
                        const SizedBox(width: 8),
                        const Text(
                          'Microphone Level',
                          style: TextStyle(color: Colors.white, fontSize: 12),
                        ),
                        const Spacer(),
                        Text(
                          'Active (16kHz)',
                          style: TextStyle(
                            color: _googleGreen.withOpacity(0.8),
                            fontSize: 11,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AnimatedBuilder(
                      animation: _vuController,
                      builder: (context, _) {
                        final val = 0.35 + (_vuController.value * 0.45);
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: val,
                            minHeight: 8,
                            backgroundColor: Colors.white.withOpacity(0.08),
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              _googleGreen,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),

              // Speaker output test button
              GestureDetector(
                onTap: _testSpeaker,
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: _isTestingSpeaker
                        ? _googleBlue.withOpacity(0.15)
                        : Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: _isTestingSpeaker
                          ? _googleBlue.withOpacity(0.5)
                          : Colors.white.withOpacity(0.08),
                    ),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        _isTestingSpeaker
                            ? Icons.volume_up
                            : Icons.volume_down_outlined,
                        size: 18,
                        color: _isTestingSpeaker ? _googleBlue : Colors.white70,
                      ),
                      const SizedBox(width: 10),
                      Text(
                        _isTestingSpeaker
                            ? 'Playing test audio chime...'
                            : 'Test Audio Output (Chime)',
                        style: TextStyle(
                          color: _isTestingSpeaker
                              ? Colors.white
                              : Colors.white.withOpacity(0.8),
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
    return Column(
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
          'Select processing pipeline for speech and query answering.',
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
                  title: 'Local Offline',
                  subtitle: 'Faster-Whisper & Piper TTS\nZero cloud latency',
                  selected: _selectedEngine == 'local',
                  icon: Icons.memory,
                  accentColor: _googleYellow,
                  onTap: () => setState(() => _selectedEngine = 'local'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: _selectionCard(
                  title: 'Cloud LLM',
                  subtitle: 'Gemini / OpenAI API\nAdvanced reasoning',
                  selected: _selectedEngine == 'cloud',
                  icon: Icons.cloud_outlined,
                  accentColor: _googleBlue,
                  onTap: () => setState(() => _selectedEngine = 'cloud'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildServicesStep() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Integrations & Providers',
          style: TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Configure connected home and audio media streaming services.',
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
              // Smart Home Provider Picker
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.home_outlined, size: 18, color: _googleYellow),
                    const SizedBox(width: 10),
                    const Text(
                      'Smart Home Provider',
                      style: TextStyle(color: Colors.white, fontSize: 12),
                    ),
                    const Spacer(),
                    DropdownButton<String>(
                      value: _selectedSmartHome,
                      dropdownColor: const Color(0xFF1E1E1E),
                      underline: const SizedBox.shrink(),
                      style: const TextStyle(color: _googleBlue, fontSize: 12),
                      items: const [
                        DropdownMenuItem(value: 'mock', child: Text('Mock Driver')),
                        DropdownMenuItem(
                          value: 'homeassistant',
                          child: Text('Home Assistant'),
                        ),
                        DropdownMenuItem(value: 'mqtt', child: Text('MQTT Broker')),
                      ],
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedSmartHome = val);
                        }
                      },
                    ),
                  ],
                ),
              ),

              // Spotify Connect Toggle
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.04),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withOpacity(0.08)),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.music_note_outlined,
                      size: 18,
                      color: _googleGreen,
                    ),
                    const SizedBox(width: 10),
                    const Text(
                      'Spotify Connect (Librespot)',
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
            ],
          ),
        ),
      ],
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
            isLastStep ? 'Finish' : 'Next',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ),
      ],
    );
  }
}
