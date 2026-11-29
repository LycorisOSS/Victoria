//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'setup_wizard.dart';

extension _SetupWizardOAuth on _SetupWizardWidgetState {

  Widget _buildSetupPortalOverlay(ThemeData theme, ColorScheme scheme) {
    final portalUrl = _setupPortalUrl ?? '';
    final isSpotify =
        portalUrl.contains(':13337') || portalUrl.endsWith('/spotify');
    return _buildOAuthSurface(scheme, [
      Icon(
        isSpotify ? Icons.music_note_rounded : Icons.devices_rounded,
        size: 40,
        color: isSpotify ? DaqiaoTheme.googleGreen : scheme.primary,
      ),
      const SizedBox(height: 8),
      Text(
        isSpotify ? 'Configure Spotify' : 'Phone Setup Portal',
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        isSpotify
            ? 'Scan this QR and proceed to configure Spotify'
            : 'Scan with your phone on the same Wi-Fi to configure your name, '
                'language, AI keys, Home Assistant, and Spotify.',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.3,
        ),
      ),
      const SizedBox(height: 12),
      LinkSharePanel(
        url: portalUrl,
        title: isSpotify ? 'Spotify' : 'Daqiao Setup',
        hint: isSpotify
            ? 'Scan this QR and proceed to configure Spotify'
            : 'Open in your phone browser',
        size: 132,
      ),
      const SizedBox(height: 12),
      TextButton(
        onPressed: () {
          widget.daemonService.stopSetupPortal();
          _refresh(() => _setupPortalUrl = null);
        },
        child: const Text('Close'),
      ),
    ]);
  }

  Widget _buildOAuthOverlay(ThemeData theme, ColorScheme scheme) {
    return _buildGoogleOAuthOverlay(theme, scheme);
  }

  Widget _buildOAuthSurface(ColorScheme scheme, List<Widget> children) {
    return Positioned.fill(
      child: Container(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: scheme.primary.withValues(alpha: 0.6)),
        ),
        padding: const EdgeInsets.all(20),
        child: Center(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: children,
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGoogleOAuthOverlay(ThemeData theme, ColorScheme scheme) {
    final verificationUrl = _oauthPromptData!['verification_url'] as String? ??
        'https://www.google.com/device';
    final userCode = _oauthPromptData!['user_code'] as String? ?? '----';

    return _buildOAuthSurface(scheme, [
      Icon(Icons.qr_code_2, size: 44, color: scheme.primary),
      const SizedBox(height: 8),
      Text(
        'Sign in with Google',
        style: theme.textTheme.titleMedium?.copyWith(
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 6),
      Text(
        'Visit $verificationUrl and enter this code:',
        textAlign: TextAlign.center,
        style: theme.textTheme.bodySmall?.copyWith(
          color: scheme.onSurfaceVariant,
          height: 1.3,
        ),
      ),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          userCode,
          style: TextStyle(
            color: scheme.onPrimaryContainer,
            fontSize: 20,
            fontWeight: FontWeight.w700,
            letterSpacing: 3,
          ),
        ),
      ),
      const SizedBox(height: 12),
      LinkSharePanel(
        url: verificationUrl,
        title: 'Google',
        hint: 'Scan with your phone, then enter the code above',
        size: 112,
      ),
      const SizedBox(height: 12),
      Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: 8),
          Text(
            'Waiting for authorization...',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      TextButton(
        onPressed: () => _refresh(() => _oauthPromptData = null),
        child: const Text('Cancel'),
      ),
    ]);
  }

  Widget _buildSuccessBanner(ThemeData theme, ColorScheme scheme) {
    return Positioned(
      top: 8,
      left: 8,
      right: 8,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: scheme.primaryContainer,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.check_circle,
              size: 16,
              color: scheme.onPrimaryContainer,
            ),
            const SizedBox(width: 8),
            Text(
              _oauthSuccessMessage!,
              style: theme.textTheme.labelLarge?.copyWith(
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LanguageRow extends StatelessWidget {
  final String title;
  final String subtitle;
  final bool selected;
  final VoidCallback onTap;
  final BorderRadius? borderRadius;

  const _LanguageRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.onTap,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final radius = borderRadius ?? BorderRadius.circular(18);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      decoration: BoxDecoration(
        color: selected ? scheme.secondaryContainer : const Color(0xFF1C1D21),
        borderRadius: radius,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: onTap,
          borderRadius: radius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: selected
                              ? scheme.onSecondaryContainer
                              : Colors.white,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: selected
                              ? scheme.onSecondaryContainer
                                  .withValues(alpha: 0.78)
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
      ),
    );
  }
}
