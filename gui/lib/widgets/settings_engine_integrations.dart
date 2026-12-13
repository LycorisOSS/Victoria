//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'setup_wizard.dart';

extension _SettingsEngineIntegrationsExtension on _SetupWizardWidgetState {
  Widget _buildEngineStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _s('ai_engine_header', 'AI assistant engine'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _s('ai_engine_sub', 'Select the speech and reasoning provider.'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          _buildEngineList(theme, scheme),
          const SizedBox(height: 14),
          if (_selectedEngine == 'gemini') ...[
            _buildInputField(
              controller: _geminiKeyController,
              label: _s('gemini_api_key', 'Gemini API Key'),
              hint: _savedSettings.hasGeminiApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : _s('from_google_ai_studio', 'From Google AI Studio'),
              obscureText: true,
              helpKey: 'gemini',
              pendingClear: _clearGeminiApiKey,
              onClear: _savedSettings.hasGeminiApiKey && !_clearGeminiApiKey
                  ? () => _updateUi(() {
                      _geminiKeyController.clear();
                      _clearGeminiApiKey = true;
                    })
                  : null,
              onChanged: (value) {
                if (value.trim().isNotEmpty && _clearGeminiApiKey) {
                  _updateUi(() => _clearGeminiApiKey = false);
                }
              },
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _geminiModelController,
              label: _s('gemini_model', 'Gemini model'),
              hint: 'gemini-flash-latest',
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(
                  _savedSettings.hasGoogleRefreshToken
                      ? Icons.check_circle_outline_rounded
                      : Icons.link_off_rounded,
                  size: 16,
                  color: _savedSettings.hasGoogleRefreshToken
                      ? DaqiaoTheme.googleGreen
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    _savedSettings.hasGoogleRefreshToken
                        ? _s('google_oauth_linked', 'Google OAuth linked')
                        : _s(
                            'google_oauth_not_linked',
                            'Google OAuth not linked',
                          ),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: _savedSettings.hasGoogleRefreshToken
                          ? DaqiaoTheme.googleGreen
                          : scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              _s('or_google_oauth', 'Or sign in with a Google OAuth client:'),
              style: theme.textTheme.labelSmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _googleClientIdController,
              label: _s('google_oauth_client_id', 'Google OAuth Client ID'),
              hint: 'TV and Limited Input client',
              helpKey: 'google_oauth',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _googleClientSecretController,
              label: _s(
                'google_oauth_client_secret',
                'Google OAuth Client Secret',
              ),
              hint: _savedSettings.hasGoogleClientSecret
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : null,
              obscureText: true,
              helpKey: 'google_oauth',
            ),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: _startGoogleOAuth,
              icon: const Icon(Icons.login, size: 18),
              label: Text(_s('sign_in_google', 'Sign in with Google')),
            ),
          ] else if (_selectedEngine == 'local') ...[
            _buildInputField(
              controller: _ollamaHostController,
              label: _s('ollama_endpoint', 'Ollama endpoint'),
              hint: 'http://localhost:11434/v1',
              helpKey: 'ollama',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _ollamaModelController,
              label: _s('ollama_model', 'Ollama model'),
              hint: 'qwen2.5:1.5b',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _ollamaApiKeyController,
              label: _s('ollama_api_key', 'Ollama API Key (optional)'),
              hint: _savedSettings.hasOllamaApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : 'Optional for LAN servers',
              obscureText: true,
              pendingClear: _clearOllamaApiKey,
              onClear: _savedSettings.hasOllamaApiKey && !_clearOllamaApiKey
                  ? () => _updateUi(() {
                      _ollamaApiKeyController.clear();
                      _clearOllamaApiKey = true;
                    })
                  : null,
              onChanged: (value) {
                if (value.trim().isNotEmpty && _clearOllamaApiKey) {
                  _updateUi(() => _clearOllamaApiKey = false);
                }
              },
            ),
          ] else if (_selectedEngine == 'openai') ...[
            _buildInputField(
              controller: _openaiKeyController,
              label: _s('openai_api_key', 'OpenAI API Key'),
              hint: _savedSettings.hasOpenAiApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : 'sk-...',
              obscureText: true,
              helpKey: 'openai',
              pendingClear: _clearOpenAiApiKey,
              onClear: _savedSettings.hasOpenAiApiKey && !_clearOpenAiApiKey
                  ? () => _updateUi(() {
                      _openaiKeyController.clear();
                      _clearOpenAiApiKey = true;
                    })
                  : null,
              onChanged: (value) {
                if (value.trim().isNotEmpty && _clearOpenAiApiKey) {
                  _updateUi(() => _clearOpenAiApiKey = false);
                }
              },
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _openaiBaseUrlController,
              label: _s('openai_base_url', 'OpenAI base URL'),
              hint: 'https://api.openai.com/v1',
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _openaiModelController,
              label: _s('model_label', 'Model'),
              hint: 'gpt-4o-mini',
            ),
          ] else if (_selectedEngine == 'groq') ...[
            _buildInputField(
              controller: _groqKeyController,
              label: _s('groq_api_key', 'Groq API Key'),
              hint: _savedSettings.hasGroqApiKey
                  ? _s('configured_keep', 'Configured; leave blank to keep')
                  : 'gsk_...',
              obscureText: true,
              helpKey: 'groq',
              pendingClear: _clearGroqApiKey,
              onClear: _savedSettings.hasGroqApiKey && !_clearGroqApiKey
                  ? () => _updateUi(() {
                      _groqKeyController.clear();
                      _clearGroqApiKey = true;
                    })
                  : null,
              onChanged: (value) {
                if (value.trim().isNotEmpty && _clearGroqApiKey) {
                  _updateUi(() => _clearGroqApiKey = false);
                }
              },
            ),
            const SizedBox(height: 8),
            _buildInputField(
              controller: _groqModelController,
              label: _s('model_label', 'Model'),
              hint: 'llama-3.3-70b-versatile',
            ),
          ] else ...[
            Text(
              '${_selectedEngine.toUpperCase()} is configured in daqiao.toml. '
              'Edit the file to change its key or model.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildEngineList(ThemeData theme, ColorScheme scheme) {
    final engines = [
      (
        value: 'gemini',
        label: 'Google Gemini',
        subtitle: _s('gemini_sub', 'Gemini Live & cloud reasoning'),
        icon: Icons.auto_awesome,
      ),
      (
        value: 'local',
        label: 'Ollama',
        subtitle: _s('ollama_sub', 'Local on-device or LAN LLM'),
        icon: Icons.memory,
      ),
      (
        value: 'openai',
        label: 'OpenAI',
        subtitle: _s('openai_sub', 'OpenAI API models'),
        icon: Icons.hub_outlined,
      ),
      (
        value: 'groq',
        label: 'Groq',
        subtitle: _s('groq_sub', 'Fast Groq inference'),
        icon: Icons.bolt_outlined,
      ),
    ];
    return Column(
      children: [
        for (var i = 0; i < engines.length; i++) ...[
          Builder(
            builder: (context) {
              final eng = engines[i];
              final selected = _selectedEngine == eng.value;
              final radius = BorderRadius.only(
                topLeft: Radius.circular(i == 0 ? 20 : 6),
                topRight: Radius.circular(i == 0 ? 20 : 6),
                bottomLeft: Radius.circular(i == engines.length - 1 ? 20 : 6),
                bottomRight: Radius.circular(i == engines.length - 1 ? 20 : 6),
              );
              return Material(
                color: selected
                    ? scheme.secondaryContainer
                    : scheme.surfaceContainer,
                borderRadius: radius,
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () => _updateUi(() => _selectedEngine = eng.value),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 18,
                      vertical: 14,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          eng.icon,
                          size: 20,
                          color: selected
                              ? scheme.onSecondaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                eng.label,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: selected
                                      ? scheme.onSecondaryContainer
                                      : scheme.onSurface,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                eng.subtitle,
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: selected
                                      ? scheme.onSecondaryContainer.withValues(
                                          alpha: 0.78,
                                        )
                                      : scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (selected)
                          Icon(
                            Icons.check_circle,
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
          if (i < engines.length - 1) const SizedBox(height: 2),
        ],
      ],
    );
  }

  List<Widget> _buildHomeAssistantGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
        decoration: BoxDecoration(
          color: scheme.surfaceContainer,
          borderRadius: _selectedSmartHome == 'homeassistant'
              ? _groupTopRadius
              : _groupFullRadius,
        ),
        child: Row(
          children: [
            Icon(Icons.home_outlined, size: 20, color: scheme.onSurfaceVariant),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _s('smart_home_provider', 'Smart home provider'),
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    _selectedSmartHome == 'homeassistant'
                        ? 'Home Assistant'
                        : _selectedSmartHome,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      if (_selectedSmartHome == 'homeassistant') ...[
        const SizedBox(height: 2),
        _buildInputField(
          controller: _haUrlController,
          label: _s('ha_url', 'Home Assistant URL'),
          hint: 'http://localhost:8123',
          borderRadius: _groupMidRadius,
        ),
        const SizedBox(height: 2),
        _buildInputField(
          controller: _haTokenController,
          label: _s('access_token', 'Access token'),
          hint: _savedSettings.hasHaToken
              ? _s('configured_keep', 'Configured; leave blank to keep')
              : null,
          obscureText: true,
          borderRadius: _groupBottomRadius,
          helpKey: 'ha_token',
        ),
      ],
    ];
  }

  List<Widget> _buildDocumentsGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.daemonService.importDocuments,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.usb_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _s('import_usb', 'Import from USB'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        _s(
                          'import_usb_sub',
                          'Import PDF, DOCX, or text files from a USB drive',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 10),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) =>
                DocumentViewerSheet(daemonService: widget.daemonService),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.description_outlined,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _s('documents_title', 'Documents'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        _s(
                          'documents_view_sub',
                          'Read imported PDF, DOCX, or text files',
                        ),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildServicesStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!widget.settingsMode) ...[
            Text(
              'Media',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
          ],
          ..._buildHomeAssistantGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildSpotifyGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildDocumentsGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildWebhostGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildNasGroup(theme, scheme),
          const SizedBox(height: 14),
          ..._buildKodiGroup(theme, scheme),
        ],
      ),
    );
  }

  bool _canApplyToggle() {
    if (widget.daemonService.isConnected || widget.daemonService.simulate) {
      return true;
    }
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Not connected to daemon; setting was not changed.'),
        ),
      );
    }
    return false;
  }

  void _applyWebhostSettings() {
    final port = int.tryParse(_webhostPortController.text.trim()) ?? 8080;
    widget.daemonService.updateConfig(
      webhostEnabled: _webhostEnabled,
      webhostPort: port.clamp(1024, 65535),
      webhostSftpEnabled: _webhostSftpEnabled,
      webhostDeveloperSshEnabled: _webhostDeveloperSshEnabled,
    );
  }

  static const _groupTopRadius = BorderRadius.vertical(
    top: Radius.circular(20),
    bottom: Radius.circular(6),
  );
  static const _groupMidRadius = BorderRadius.all(Radius.circular(6));
  static const _groupBottomRadius = BorderRadius.vertical(
    top: Radius.circular(6),
    bottom: Radius.circular(20),
  );
  static const _groupFullRadius = BorderRadius.all(Radius.circular(20));

  static String _formatDownloadRate(int bps) {
    if (bps >= 1024 * 1024) {
      return '${(bps / (1024 * 1024)).toStringAsFixed(1)} MB/s';
    }
    if (bps >= 1024) {
      return '${(bps / 1024).toStringAsFixed(0)} KB/s';
    }
    return '$bps B/s';
  }

  List<Widget> _buildSpotifyGroup(ThemeData theme, ColorScheme scheme) {
    final isDownloading = _soloistDownloadState == 'downloading';
    final isInstalled = _soloistDownloadState == 'installed';
    final hasConfiguredSpotify =
        !_spotifyResetPending &&
        (_savedSettings.hasSpotifySoloistApiKey ||
            _savedSettings.hasSpotifyWebApi ||
            widget.daemonService.currentMedia.isConfigured);
    String downloadSubtitle;
    if (isDownloading) {
      final pctText = _soloistDownloadProgress > 0
          ? '$_soloistDownloadProgress%'
          : '...';
      final rateText = _soloistDownloadSpeedBps > 0
          ? ' • ${_formatDownloadRate(_soloistDownloadSpeedBps)}'
          : '';
      downloadSubtitle = 'Downloading Soloist... $pctText$rateText';
    } else if (_soloistDownloadMessage.isNotEmpty) {
      downloadSubtitle = _soloistDownloadMessage;
    } else if (isInstalled) {
      downloadSubtitle = _s('soloist_installed', 'Installed');
    } else {
      downloadSubtitle = _s(
        'soloist_required_note',
        'Soloist must be installed for Spotify to work',
      );
    }

    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupTopRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: (isDownloading || isInstalled)
              ? null
              : () {
                  if (!widget.daemonService.isConnected) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text(
                          'Connect to the daemon to download Soloist.',
                        ),
                      ),
                    );
                    return;
                  }
                  _updateUi(() {
                    _soloistDownloadState = 'downloading';
                    _soloistDownloadProgress = 0;
                    _soloistDownloadSpeedBps = 0;
                    _soloistDownloadMessage = 'Downloading Soloist...';
                  });
                  widget.daemonService.downloadBinary('soloist');
                },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  isInstalled
                      ? Icons.check_circle_outline_rounded
                      : Icons.download_rounded,
                  size: 20,
                  color: isInstalled
                      ? DaqiaoTheme.googleGreen
                      : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _s('download_soloist', 'Download Soloist'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        downloadSubtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (isDownloading)
                  SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      value: _soloistDownloadProgress > 0
                          ? _soloistDownloadProgress / 100.0
                          : null,
                      strokeWidth: 2,
                    ),
                  )
                else if (!isInstalled)
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
              ],
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupMidRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _spotifyAlbumWallpaper,
          onChanged: (value) {
            _updateUi(() => _spotifyAlbumWallpaper = value);
            saveSpotifyAlbumWallpaper(value);
          },
          secondary: Icon(
            Icons.album_outlined,
            size: 20,
            color: DaqiaoTheme.googleGreen,
          ),
          title: Text(_s('spotify_album_wallpaper', 'Album art wallpaper')),
          subtitle: Text(
            _s(
              'spotify_album_wallpaper_sub',
              'Show playing album cover on home screen',
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: hasConfiguredSpotify
            ? _groupMidRadius
            : _groupBottomRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () {
            if (!widget.daemonService.isConnected) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Connect to the daemon to configure Spotify.'),
                ),
              );
              return;
            }
            widget.daemonService.startSetupPortal(page: 'spotify');
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(
                  Icons.qr_code_2_rounded,
                  size: 20,
                  color: DaqiaoTheme.googleGreen,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        hasConfiguredSpotify
                            ? _s('repair_spotify', 'Re-pair Spotify')
                            : _s('configure_spotify', 'Configure Spotify'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        hasConfiguredSpotify
                            ? 'Configured • Scan QR on phone to update'
                            : 'Scan QR on phone to link Soloist and Web API',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      ),
      if (hasConfiguredSpotify) ...[
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              if (!widget.daemonService.isConnected) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Connect to the daemon to reset Spotify.'),
                  ),
                );
                return;
              }
              widget.daemonService.updateConfig(
                spotifySoloistApiKey: '',
                spotifyClientId: '',
                spotifyClientSecret: '',
                spotifyRefreshToken: '',
              );
              _updateUi(() => _spotifyResetPending = true);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Spotify configuration cleared.')),
              );
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.delete_outline_rounded,
                    size: 20,
                    color: scheme.error,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('reset_spotify', 'Delete / reset Spotify'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  void _applyNasSettings() {
    final pass = _nasPassController.text.trim();
    final share = _nasShareController.text.trim();
    widget.daemonService.updateConfig(
      nasEnabled: _nasEnabled,
      nasShareName: share.isNotEmpty ? share : null,
      nasReadOnly: _nasReadOnly,
      nasGuestOk: _nasGuestOk,
      nasUsername: _nasUserController.text.trim(),
      nasPassword: pass.isNotEmpty ? pass : null,
    );
  }

  List<Widget> _buildWebhostGroup(ThemeData theme, ColorScheme scheme) {
    final expanded =
        _webhostEnabled || _webhostSftpEnabled || _webhostDeveloperSshEnabled;
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupTopRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _webhostEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            _updateUi(() => _webhostEnabled = val);
            _applyWebhostSettings();
          },
          secondary: Icon(
            Icons.language_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(_s('webhost_title', 'Web Hosting')),
          subtitle: Text(
            _s(
              'webhost_subtitle',
              'Host static files from /srv/daqiao/www/html (disabled by default)',
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _groupMidRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _webhostSftpEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            _updateUi(() => _webhostSftpEnabled = val);
            _applyWebhostSettings();
          },
          secondary: Icon(
            Icons.upload_file_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(
            _s('webhost_sftp_enable', 'SFTP deploy (chrooted webhost)'),
          ),
          subtitle: Text(
            _s(
              'webhost_sftp_sub',
              'Allow sftp/rsync to /srv/daqiao/www without shell access',
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Material(
        color: scheme.surfaceContainer,
        borderRadius: expanded ? _groupMidRadius : _groupBottomRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _webhostDeveloperSshEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            _updateUi(() => _webhostDeveloperSshEnabled = val);
            _applyWebhostSettings();
          },
          secondary: Icon(
            Icons.terminal_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(
            _s('webhost_dev_ssh_enable', 'Developer SSH (daqiao shell)'),
          ),
          subtitle: Text(
            _s(
              'webhost_dev_ssh_sub',
              'Key-only SSH shell access for custom apps',
            ),
          ),
        ),
      ),
      if (expanded) ...[
        const SizedBox(height: 2),
        _buildInputField(
          controller: _webhostPortController,
          label: _s('webhost_port', 'Port'),
          hint: '8080',
          borderRadius: _groupMidRadius,
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.daemonService.startSetupPortal(page: 'webhost'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.vpn_key_outlined,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _s('webhost_ssh_key', 'SSH public key'),
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: scheme.onSurface,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        Text(
                          _savedSettings.webhostSshPublicKey.isNotEmpty
                              ? 'Configured • Manage via phone setup portal'
                              : 'Configure via phone setup portal',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.qr_code_2_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _applyWebhostSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.save_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('apply_btn', 'Apply'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.daemonService.startSetupPortal(page: 'webhost'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.qr_code_2_rounded,
                    size: 20,
                    color: scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('setup_via_phone', 'Phone Setup'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildNasGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _nasEnabled ? _groupTopRadius : _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _nasEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            _updateUi(() => _nasEnabled = val);
            _applyNasSettings();
          },
          secondary: Icon(
            Icons.dns_outlined,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(_s('nas_title', 'Network Storage (NAS)')),
          subtitle: Text(
            _s(
              'nas_subtitle',
              'Share /srv/daqiao/nas over SMB/CIFS (disabled by default)',
            ),
          ),
        ),
      ),
      if (_nasEnabled) ...[
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            value: _nasReadOnly,
            onChanged: (val) {
              if (!_canApplyToggle()) return;
              _updateUi(() => _nasReadOnly = val);
              _applyNasSettings();
            },
            secondary: Icon(
              Icons.lock_outline_rounded,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            title: Text(_s('nas_read_only', 'Read-only share')),
          ),
        ),
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupMidRadius,
          clipBehavior: Clip.antiAlias,
          child: SwitchListTile(
            value: _nasGuestOk,
            onChanged: (val) {
              if (!_canApplyToggle()) return;
              _updateUi(() => _nasGuestOk = val);
              _applyNasSettings();
            },
            secondary: Icon(
              Icons.group_outlined,
              size: 20,
              color: scheme.onSurfaceVariant,
            ),
            title: Text(_s('nas_guest_ok', 'Allow guest access')),
          ),
        ),
        const SizedBox(height: 2),
        _buildInputField(
          controller: _nasShareController,
          label: _s('nas_share_name', 'Share name'),
          hint: 'daqiao',
          borderRadius: _groupMidRadius,
        ),
        if (!_nasGuestOk) ...[
          const SizedBox(height: 2),
          _buildInputField(
            controller: _nasUserController,
            label: _s('nas_username', 'Username'),
            hint: 'daqiao',
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          _buildInputField(
            controller: _nasPassController,
            label: _s('nas_password', 'Password'),
            obscureText: true,
            borderRadius: _groupMidRadius,
          ),
        ],
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: _applyNasSettings,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(Icons.save_outlined, size: 20, color: scheme.primary),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('apply_btn', 'Apply'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildKodiGroup(ThemeData theme, ColorScheme scheme) {
    return [
      Material(
        color: scheme.surfaceContainer,
        borderRadius: _kodiEnabled ? _groupTopRadius : _groupFullRadius,
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          value: _kodiEnabled,
          onChanged: (val) {
            if (!_canApplyToggle()) return;
            _updateUi(() => _kodiEnabled = val);
            widget.daemonService.updateConfig(kodiEnabled: val);
          },
          secondary: Icon(
            Icons.tv_rounded,
            size: 20,
            color: scheme.onSurfaceVariant,
          ),
          title: Text(_s('kodi_title', 'Kodi')),
          subtitle: Text(
            _s(
              'kodi_subtitle',
              'Show Kodi launcher on home screen (disabled by default)',
            ),
          ),
        ),
      ),
      if (_kodiEnabled) ...[
        const SizedBox(height: 2),
        Material(
          color: scheme.surfaceContainer,
          borderRadius: _groupBottomRadius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => widget.daemonService.sendKodiCommand('launch'),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 20,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      _s('kodi_launch', 'Launch Kodi'),
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    ];
  }

  Widget _buildIntegrationSection() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (_integrationSubpage != null) {
      final List<Widget> subContent;
      switch (_integrationSubpage) {
        case 'spotify':
          subContent = _buildSpotifyGroup(theme, scheme);
          break;
        case 'homeassistant':
          subContent = _buildHomeAssistantGroup(theme, scheme);
          break;
        case 'documents':
          subContent = _buildDocumentsGroup(theme, scheme);
          break;
        case 'nas':
          subContent = _buildNasGroup(theme, scheme);
          break;
        case 'kodi':
          subContent = _buildKodiGroup(theme, scheme);
          break;
        case 'webhost':
        default:
          subContent = _buildWebhostGroup(theme, scheme);
          break;
      }

      return SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Material(
              color: scheme.surfaceContainer,
              borderRadius: _groupFullRadius,
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _updateUi(() => _integrationSubpage = null),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.arrow_back_rounded,
                        size: 20,
                        color: scheme.onSurface,
                      ),
                      const SizedBox(width: 12),
                      Text(
                        _s('integration_title', 'Integration'),
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            ...subContent,
          ],
        ),
      );
    }

    Widget menuRow({
      required String id,
      required IconData icon,
      required Color iconColor,
      required String title,
      required String subtitle,
      required BorderRadius borderRadius,
    }) {
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: borderRadius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => _updateUi(() => _integrationSubpage = id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Icon(icon, size: 22, color: iconColor),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: scheme.onSurface,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
      );
    }

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _s('integration_title', 'Integration'),
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            _s('integration_sub', 'NAS, Spotify, and page hosting'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          menuRow(
            id: 'spotify',
            icon: Icons.music_note_outlined,
            iconColor: DaqiaoTheme.googleGreen,
            title: _s('spotify', 'Spotify'),
            subtitle: _s(
              'integration_spotify_sub',
              'Soloist and Spotify Connect',
            ),
            borderRadius: _groupTopRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'nas',
            icon: Icons.dns_outlined,
            iconColor: scheme.onSurfaceVariant,
            title: _s('nas_title', 'Network Storage (NAS)'),
            subtitle: _s('integration_nas_sub', 'SMB network file sharing'),
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'webhost',
            icon: Icons.language_rounded,
            iconColor: scheme.onSurfaceVariant,
            title: _s('integration_webhost_title', 'Page hosting'),
            subtitle: _s(
              'integration_webhost_sub',
              'Static site, SFTP, and SSH',
            ),
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'homeassistant',
            icon: Icons.home_outlined,
            iconColor: scheme.onSurfaceVariant,
            title: _s('smart_home_provider', 'Smart home'),
            subtitle: 'Home Assistant',
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'documents',
            icon: Icons.description_outlined,
            iconColor: scheme.onSurfaceVariant,
            title: _s('documents_title', 'Documents'),
            subtitle: _s(
              'documents_view_sub',
              'Import from USB and read documents',
            ),
            borderRadius: _groupMidRadius,
          ),
          const SizedBox(height: 2),
          menuRow(
            id: 'kodi',
            icon: Icons.tv_rounded,
            iconColor: scheme.onSurfaceVariant,
            title: _s('kodi_title', 'Kodi'),
            subtitle: _s('integration_kodi_sub', 'DRM media center'),
            borderRadius: _groupBottomRadius,
          ),
        ],
      ),
    );
  }
}
