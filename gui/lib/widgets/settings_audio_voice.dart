//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'setup_wizard.dart';

extension _SettingsAudioVoiceExtension on _SetupWizardWidgetState {
  Widget _buildVoiceMatchStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final phraseText = _wakePhraseController.text.trim().isEmpty
        ? _wakePhrase
        : _wakePhraseController.text.trim();

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.settingsMode) ...[
            Text(
              'Voice match',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            _s(
              'voice_match_sub',
              'Set your assistant wake name, then say it twice and once in a longer sentence so Victoria learns how you pronounce it.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _buildInputField(
            controller: _wakePhraseController,
            label: _s('wake_phrase_label', 'Wake phrase (assistant name)'),
            hint: 'hey victoria',
          ),
          const SizedBox(height: 12),
          _buildSurfaceCard(
            scheme,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    for (var i = 0; i < _enrollTotal; i++) ...[
                      Expanded(
                        child: Container(
                          height: 5,
                          margin: EdgeInsets.only(
                            right: i < _enrollTotal - 1 ? 6 : 0,
                          ),
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(3),
                            color: i < _enrollStep
                                ? VictoriaTheme.googleGreen
                                : (_wakeEnrolling && i == _enrollStep
                                      ? scheme.primary
                                      : scheme.surfaceContainerHighest),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 12),
                if (_enrollDone) ...[
                  Row(
                    children: [
                      const Icon(
                        Icons.check_circle_rounded,
                        size: 20,
                        color: VictoriaTheme.googleGreen,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _s(
                          'voice_match_complete',
                          'Voice match complete for "{phrase}"',
                        ).replaceAll('{phrase}', phraseText),
                        style: theme.textTheme.labelLarge,
                      ),
                    ],
                  ),
                ] else if (_wakeEnrolling && _enrollPrompt.isNotEmpty) ...[
                  Text(
                    _s('voice_match_step', 'Step {step} of {total} — Say:')
                        .replaceAll('{step}', '${_enrollStep + 1}')
                        .replaceAll('{total}', '$_enrollTotal'),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '"$_enrollPrompt"',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ] else ...[
                  Text(
                    _s(
                      'voice_match_tap',
                      'Tap below to train "{phrase}" (3 short phrases).',
                    ).replaceAll('{phrase}', phraseText),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                if (_enrollHeard.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    _enrollLearned.isNotEmpty
                        ? _s(
                                'voice_match_learned',
                                'Heard: "{heard}" (learned "{learned}")',
                              )
                              .replaceAll('{heard}', _enrollHeard)
                              .replaceAll('{learned}', _enrollLearned)
                        : _s(
                            'voice_match_heard',
                            'Heard: "{heard}"',
                          ).replaceAll('{heard}', _enrollHeard),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: () {
                        if (!widget.daemonService.isConnected) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Connect to the daemon first.'),
                            ),
                          );
                          return;
                        }
                        if (_wakeEnrolling) {
                          widget.daemonService.stopWakeEnroll();
                          _updateUi(() => _wakeEnrolling = false);
                        } else {
                          _updateUi(() {
                            _wakeEnrolling = true;
                            _enrollDone = false;
                            _enrollStep = 0;
                            _enrollHeard = '';
                            _enrollLearned = '';
                          });
                          widget.daemonService.startWakeEnroll(phraseText);
                        }
                      },
                      icon: Icon(
                        _wakeEnrolling ? Icons.stop_rounded : Icons.mic_rounded,
                        size: 18,
                      ),
                      label: Text(
                        _wakeEnrolling
                            ? 'Stop'
                            : (_enrollDone
                                  ? _s('retrain', 'Retrain')
                                  : _s(
                                      'start_voice_match',
                                      'Start voice match',
                                    )),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioCalibrationStep() {
    if (!_audioOutputsLoaded) {
      _audioOutputsLoaded = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _loadAudioOutputs();
      });
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        if (!widget.settingsMode) ...[
          Text(
            'Audio calibration',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
        ],
        Text(
          _s(
            'audio_calibration_sub',
            'Check microphone input and test speaker playback.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(20),
              topRight: Radius.circular(20),
              bottomLeft: Radius.circular(6),
              bottomRight: Radius.circular(6),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.mic_none_rounded,
                    size: 20,
                    color: VictoriaTheme.googleGreen,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    _s('microphone_level', 'Microphone level'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'Live VU',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ValueListenableBuilder<
                ({double level, bool isVirtual, bool unavailable})
              >(
                valueListenable: _audioLevelNotifier,
                builder: (context, audio, _) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: audio.level,
                          minHeight: 8,
                          backgroundColor: scheme.surfaceContainerLowest,
                          color: VictoriaTheme.googleGreen,
                        ),
                      ),
                      const SizedBox(height: 8),
                      ValueListenableBuilder<bool>(
                        valueListenable: widget.daemonService.connection,
                        builder: (context, connected, _) {
                          if (!connected) {
                            return Text(
                              'Daemon not connected; calibration is unavailable.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.error,
                              ),
                            );
                          }
                          if (audio.unavailable) {
                            return Text(
                              'No microphone detected; audio input is unavailable.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.error,
                              ),
                            );
                          }
                          if (audio.isVirtual) {
                            return Text(
                              'No microphone detected; level is simulated.',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: scheme.error,
                              ),
                            );
                          }
                          return const SizedBox.shrink();
                        },
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(6),
            topRight: Radius.circular(6),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(20),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _testSpeaker,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
              child: Row(
                children: [
                  Icon(
                    Icons.volume_up_outlined,
                    size: 20,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _isTestingSpeaker
                              ? _s('speaking', 'Speaking...')
                              : _s('test_speaker', 'Test speaker'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          _s(
                            'test_speaker_sub',
                            'Play a sample phrase on the audio output',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (_isTestingSpeaker)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  else
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 22,
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.speaker_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _s('audio_output', 'Audio output'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          _s(
                            'audio_output_sub',
                            'Select which speaker card plays audio',
                          ),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: _loadAudioOutputs,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    tooltip: _s('refresh', 'Refresh'),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in _audioOutputOptions)
                    ChoiceChip(
                      label: Text(opt.label),
                      selected: _selectedAudioOutput == opt.value,
                      onSelected: (_) {
                        _updateUi(() => _selectedAudioOutput = opt.value);
                      },
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
