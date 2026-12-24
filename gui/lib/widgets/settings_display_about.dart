//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'setup_wizard.dart';

extension _SettingsDisplayAboutExtension on _SetupWizardWidgetState {
  void _applyDisplayScale(DisplayScaleConfig next) {
    _updateUi(() => _displayScale = next);
    saveDisplayScaleConfig(next);
    DisplayScaleScope.maybeNotifierOf(context)?.value = next;
    widget.daemonService.sendConfigUpdate({
      'display_dpi': next.displayDpi,
      'display_scale': double.parse(next.displayScale.toStringAsFixed(2)),
      'font_scale': double.parse(next.fontScale.toStringAsFixed(2)),
    });
  }

  void _applyScreenTimeout(int dimAfterSeconds, int blankAfterSeconds) {
    final next = _displaySettings.copyWith(
      dimAfterSeconds: dimAfterSeconds,
      blankAfterSeconds: blankAfterSeconds,
    );
    _updateUi(() => _displaySettings = next);
    DisplaySettingsScope.maybeNotifierOf(context)?.value = next;
    widget.daemonService.sendConfigUpdate({
      'dim_after_seconds': dimAfterSeconds,
      'blank_after_seconds': blankAfterSeconds,
    });
  }

  String _formatTimeoutLabel(int seconds) {
    if (seconds <= 0) return 'Never';
    if (seconds < 60) return '${seconds}s';
    final minutes = seconds ~/ 60;
    return '$minutes min';
  }

  Widget _buildDisplaySizeStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = MediaQuery.of(context);
    final physicalSize = Size(
      media.size.width * media.devicePixelRatio,
      media.size.height * media.devicePixelRatio,
    );
    final autoDpi = DisplayScaleConfig.recommendedDpiForPhysicalSize(
      physicalSize,
    );
    final effectiveDpi = _displayScale.effectiveDpiFor(physicalSize);
    final displayIdx = DisplayScaleConfig.nearestStepIndex(
      DisplayScaleConfig.displayScaleSteps,
      _displayScale.displayScale,
    );
    final fontIdx = DisplayScaleConfig.nearestStepIndex(
      DisplayScaleConfig.fontScaleSteps,
      _displayScale.fontScale,
    );

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        Text(
          'Adjust display DPI and text size to fit your screen.',
          style: theme.textTheme.bodySmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 14),
        // Live preview card (Android Display size and text style)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: scheme.outlineVariant.withValues(alpha: 0.35),
            ),
          ),
          child: MediaQuery(
            data: media.copyWith(
              textScaler: TextScaler.linear(_displayScale.fontScale),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Preview',
                      style: theme.textTheme.labelMedium?.copyWith(
                        color: scheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${physicalSize.width.round()}×${physicalSize.height.round()} • $effectiveDpi dpi',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.primaryContainer,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    'Hey Victoria, what is the weather today?',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onPrimaryContainer,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Text(
                    'It is 24°C and partly cloudy outside.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        // Display size slider
        Container(
          padding: const EdgeInsets.all(16),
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
                  Text(
                    'Display size',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${DisplayScaleConfig.scaleLabel(_displayScale.displayScale)} ($effectiveDpi dpi)',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.remove_rounded),
                    tooltip: 'Smaller display size',
                    onPressed: displayIdx > 0
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              displayScale: DisplayScaleConfig
                                  .displayScaleSteps[displayIdx - 1],
                            ),
                          )
                        : null,
                  ),
                  Expanded(
                    child: Slider(
                      value: displayIdx.toDouble(),
                      min: 0,
                      max: (DisplayScaleConfig.displayScaleSteps.length - 1)
                          .toDouble(),
                      divisions:
                          DisplayScaleConfig.displayScaleSteps.length - 1,
                      label: DisplayScaleConfig.scaleLabel(
                        _displayScale.displayScale,
                      ),
                      onChanged: (v) {
                        final nextScale =
                            DisplayScaleConfig.displayScaleSteps[v.round()];
                        _applyDisplayScale(
                          _displayScale.copyWith(displayScale: nextScale),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add_rounded),
                    tooltip: 'Larger display size',
                    onPressed:
                        displayIdx <
                            DisplayScaleConfig.displayScaleSteps.length - 1
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              displayScale: DisplayScaleConfig
                                  .displayScaleSteps[displayIdx + 1],
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        // Font size slider
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Font size',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '${DisplayScaleConfig.scaleLabel(_displayScale.fontScale)} (${(_displayScale.fontScale * 100).round()}%)',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(Icons.text_decrease_rounded),
                    tooltip: 'Smaller font size',
                    onPressed: fontIdx > 0
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              fontScale: DisplayScaleConfig
                                  .fontScaleSteps[fontIdx - 1],
                            ),
                          )
                        : null,
                  ),
                  Expanded(
                    child: Slider(
                      value: fontIdx.toDouble(),
                      min: 0,
                      max: (DisplayScaleConfig.fontScaleSteps.length - 1)
                          .toDouble(),
                      divisions: DisplayScaleConfig.fontScaleSteps.length - 1,
                      label: DisplayScaleConfig.scaleLabel(
                        _displayScale.fontScale,
                      ),
                      onChanged: (v) {
                        final nextScale =
                            DisplayScaleConfig.fontScaleSteps[v.round()];
                        _applyDisplayScale(
                          _displayScale.copyWith(fontScale: nextScale),
                        );
                      },
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.text_increase_rounded),
                    tooltip: 'Larger font size',
                    onPressed:
                        fontIdx < DisplayScaleConfig.fontScaleSteps.length - 1
                        ? () => _applyDisplayScale(
                            _displayScale.copyWith(
                              fontScale: DisplayScaleConfig
                                  .fontScaleSteps[fontIdx + 1],
                            ),
                          )
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 3),
        // Base DPI override presets
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(6),
              topRight: Radius.circular(6),
              bottomLeft: Radius.circular(20),
              bottomRight: Radius.circular(20),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Base DPI level',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _displayScale.displayDpi == 0
                        ? 'Auto ($autoDpi dpi)'
                        : '${_displayScale.displayDpi} dpi',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final dpi in DisplayScaleConfig.dpiPresets)
                    ChoiceChip(
                      label: Text(dpi == 0 ? 'Auto ($autoDpi)' : '$dpi dpi'),
                      selected: _displayScale.displayDpi == dpi,
                      onSelected: (_) => _applyDisplayScale(
                        _displayScale.copyWith(displayDpi: dpi),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        // Screen timeout presets
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    'Screen timeout',
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    _formatTimeoutLabel(_displaySettings.blankAfterSeconds),
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Turn off the display after inactivity.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in const [
                    (dim: 30, blank: 60),
                    (dim: 60, blank: 180),
                    (dim: 150, blank: 300),
                    (dim: 300, blank: 600),
                    (dim: 900, blank: 1800),
                    (dim: 0, blank: 0),
                  ])
                    ChoiceChip(
                      label: Text(_formatTimeoutLabel(preset.blank)),
                      selected:
                          _displaySettings.blankAfterSeconds == preset.blank,
                      onSelected: (_) =>
                          _applyScreenTimeout(preset.dim, preset.blank),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: _displayScale.isDefault
                ? null
                : () => _applyDisplayScale(const DisplayScaleConfig()),
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Reset settings'),
          ),
        ),
      ],
    );
  }

  Widget _buildAboutDeviceStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    if (_deviceInfo == null && !_loadingDeviceInfo) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _deviceInfo == null && !_loadingDeviceInfo) {
          _loadDeviceInfo();
        }
      });
    }
    final info = _deviceInfo;
    final media = widget.daemonService.currentMedia;

    Widget buildGroup(List<({String label, String value})> rows) {
      return Column(
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              decoration: BoxDecoration(
                color: scheme.surfaceContainer,
                borderRadius: BorderRadius.only(
                  topLeft: Radius.circular(i == 0 ? 20 : 6),
                  topRight: Radius.circular(i == 0 ? 20 : 6),
                  bottomLeft: Radius.circular(i == rows.length - 1 ? 20 : 6),
                  bottomRight: Radius.circular(i == rows.length - 1 ? 20 : 6),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    rows[i].label,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    rows[i].value,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            if (i < rows.length - 1) const SizedBox(height: 2),
          ],
        ],
      );
    }

    Future<void> openRenameDialog() async {
      final editCtrl = TextEditingController(
        text: _deviceNameController.text.trim().isNotEmpty
            ? _deviceNameController.text.trim()
            : 'Victoria',
      );
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) {
          return AlertDialog(
            title: Text(_s('device_name', 'Device name')),
            content: TextField(
              controller: editCtrl,
              autofocus: true,
              maxLength: 64,
              decoration: InputDecoration(
                hintText: _s('enter_device_name', 'Victoria'),
              ),
              onSubmitted: (val) => Navigator.of(ctx).pop(val.trim()),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: Text(_s('cancel', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(editCtrl.text.trim()),
                child: Text(_s('save', 'Save')),
              ),
            ],
          );
        },
      );
      editCtrl.dispose();
      if (result == null || !mounted) return;
      if (result.isEmpty) {
        _showNotice('Device name cannot be empty.');
        return;
      }
      _deviceNameController.text = result;
      widget.daemonService.updateConfig(deviceName: result);
      _updateUi(() {});
      _showNotice('Device name saved: $result');
    }

    final currentDeviceName = _deviceNameController.text.trim().isNotEmpty
        ? _deviceNameController.text.trim()
        : 'Victoria';

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        // Grouped Device name row with pen edit button + Refresh
        Material(
          color: scheme.surfaceContainer,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(6),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: openRenameDialog,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _s('device_name', 'Device name'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w500,
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          currentDeviceName,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: openRenameDialog,
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    tooltip: _s('device_name', 'Device name'),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        buildGroup([
          (
            label: _s('victoria_status', 'Victoria status'),
            value: widget.daemonService.connection.value
                ? 'Daemon connected • ${widget.daemonService.language}'
                : 'Daemon disconnected',
          ),
          (
            label: _s('running_processes', 'Running processes'),
            value:
                info?.processes ??
                (_loadingDeviceInfo ? 'Scanning...' : 'Unknown'),
          ),
          (
            label: _s('spotify_integration', 'Spotify integration'),
            value: media.isConfigured
                ? 'Connected${media.deviceName != null ? " (${media.deviceName})" : ""}'
                : 'Not configured',
          ),
        ]),
        const SizedBox(height: 14),
        buildGroup([
          (
            label: _s('device_model', 'Device model'),
            value:
                info?.model ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('os_version', 'OS version'),
            value:
                info?.osVersion ??
                (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('kernel_version', 'Kernel version'),
            value:
                info?.kernel ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('cpu', 'CPU'),
            value: info?.cpu ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('memory_ram', 'Memory (RAM)'),
            value: info?.ram ?? (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
          (
            label: _s('root_storage', 'Root storage'),
            value:
                info?.storage ??
                (_loadingDeviceInfo ? 'Reading...' : 'Unknown'),
          ),
        ]),
        const SizedBox(height: 14),
        buildGroup([
          (
            label: _s('connected_audio', 'Connected audio devices'),
            value: info != null
                ? info.audioDevices.join('\n')
                : (_loadingDeviceInfo ? 'Scanning ALSA...' : 'Unknown'),
          ),
          (
            label: _s('connected_usb', 'Connected USB devices'),
            value: info != null
                ? info.usbDevices.join('\n')
                : (_loadingDeviceInfo ? 'Scanning USB...' : 'Unknown'),
          ),
        ]),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton.icon(
            onPressed: _loadingDeviceInfo ? null : _loadDeviceInfo,
            icon: const Icon(Icons.refresh_rounded, size: 18),
            label: Text(_s('refresh', 'Refresh')),
          ),
        ),
      ],
    );
  }

  void _saveSettings() {
    if (_nameController.text.trim().isEmpty) {
      _showNotice('Enter your name to continue.');
      return;
    }
    _saveConfiguration();
  }

  Widget _buildBackdropStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final options = [
      (
        mode: BackdropMode.froggy,
        title: _s('froggy_weather', 'Froggy weather'),
        subtitle: _s('froggy_weather_sub', 'Animated weather frog landscape'),
        icon: Icons.park_outlined,
      ),
      (
        mode: BackdropMode.googleBackdrop,
        title: _s('google_backdrop', 'Google Backdrop'),
        subtitle: _s('google_backdrop_sub', 'Rotating ambient photography'),
        icon: Icons.photo_library_outlined,
      ),
      (
        mode: BackdropMode.minimalDark,
        title: _s('minimal_dark', 'Minimal dark'),
        subtitle: _s(
          'minimal_dark_sub',
          'Clean OLED gradient with clock and status pills',
        ),
        icon: Icons.contrast_outlined,
      ),
    ];

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.settingsMode) ...[
            Text(
              _s('sec_backdrop_title', 'Backdrop'),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
          ],
          Text(
            _s(
              'backdrop_choose_home',
              'Choose what appears behind the clock on the home screen.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < options.length; i++) ...[
            Builder(
              builder: (context) {
                final opt = options[i];
                final isSelected = _backdropMode == opt.mode;
                final radius = BorderRadius.only(
                  topLeft: Radius.circular(i == 0 ? 20 : 6),
                  topRight: Radius.circular(i == 0 ? 20 : 6),
                  bottomLeft: Radius.circular(i == options.length - 1 ? 20 : 6),
                  bottomRight: Radius.circular(
                    i == options.length - 1 ? 20 : 6,
                  ),
                );
                return Material(
                  color: isSelected
                      ? scheme.secondaryContainer
                      : scheme.surfaceContainer,
                  borderRadius: radius,
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () {
                      _updateUi(() => _backdropMode = opt.mode);
                      saveBackdropMode(opt.mode);
                    },
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 14,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            opt.icon,
                            size: 22,
                            color: isSelected
                                ? scheme.onSecondaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  opt.title,
                                  style: theme.textTheme.labelLarge?.copyWith(
                                    color: isSelected
                                        ? scheme.onSecondaryContainer
                                        : scheme.onSurface,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  opt.subtitle,
                                  style: theme.textTheme.bodySmall?.copyWith(
                                    color: isSelected
                                        ? scheme.onSecondaryContainer
                                              .withValues(alpha: 0.78)
                                        : scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (isSelected)
                            Icon(
                              Icons.check_circle_rounded,
                              size: 20,
                              color: scheme.onSecondaryContainer,
                            ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            if (i < options.length - 1) const SizedBox(height: 2),
          ],
        ],
      ),
    );
  }

  Widget _buildFinishStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.check_circle_outline, size: 56, color: scheme.primary),
          const SizedBox(height: 16),
          Text(
            'Setup finished. Enjoy!',
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Say "$_wakePhrase" to start.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLanguageStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _s('choose_language', 'Choose assistant language'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _s(
              'choose_language_sub',
              'Sets the speech recognition and voice model.',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          for (
            var i = 0;
            i < _SetupWizardWidgetState._languageOptions.length;
            i++
          ) ...[
            _LanguageRow(
              title: _SetupWizardWidgetState._languageOptions[i].title,
              subtitle: _SetupWizardWidgetState._languageOptions[i].subtitle,
              selected: _selectedLanguage.startsWith(
                _SetupWizardWidgetState._languageOptions[i].code,
              ),
              borderRadius: _groupedCardRadius(
                i,
                _SetupWizardWidgetState._languageOptions.length,
              ),
              onTap: () {
                final loc = _SetupWizardWidgetState._languageOptions[i].locale;
                _updateUi(() => _selectedLanguage = loc);
                widget.daemonService.setLanguage(loc);
              },
            ),
            if (i < _SetupWizardWidgetState._languageOptions.length - 1)
              const SizedBox(height: 2),
          ],
          const SizedBox(height: 14),
          _buildInputField(
            controller: _nameController,
            label: _s('your_name', 'Your name *'),
            hint: _s('enter_your_name', 'Enter your name'),
          ),
          const SizedBox(height: 12),
          _buildInputField(
            controller: _deviceNameController,
            label: _s('device_name', 'Device name'),
            hint: _s('enter_device_name', 'Victoria'),
          ),
        ],
      ),
    );
  }
}
