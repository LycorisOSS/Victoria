//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';
import '../theme.dart';

class SystemUpdateView extends StatefulWidget {
  final DaemonService daemonService;

  const SystemUpdateView({super.key, required this.daemonService});

  @override
  State<SystemUpdateView> createState() => _SystemUpdateViewState();
}

class _SystemUpdateViewState extends State<SystemUpdateView> {
  late OtaUpdateState _ota;
  StreamSubscription<OtaUpdateState>? _otaSub;

  @override
  void initState() {
    super.initState();
    _ota = widget.daemonService.currentOta;
    _otaSub = widget.daemonService.otaEvents.listen((next) {
      if (mounted) {
        setState(() => _ota = next);
      }
    });
    widget.daemonService.requestOtaStatus();
  }

  @override
  void dispose() {
    _otaSub?.cancel();
    super.dispose();
  }

  static String _formatBytes(int bytes) {
    if (bytes <= 0) return '';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).round()} KB';
    }
    return '$bytes B';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final phase = _ota.phase;

    final Color accent;
    final IconData heroIcon;
    final String headline;
    final String subtitle;

    switch (phase) {
      case OtaUpdatePhase.checking:
        accent = scheme.primary;
        heroIcon = Icons.sync_rounded;
        headline = 'Checking for updates';
        subtitle = _ota.message.isNotEmpty
            ? _ota.message
            : 'Contacting GitHub Releases...';
        break;
      case OtaUpdatePhase.available:
        accent = scheme.primary;
        heroIcon = Icons.system_update_rounded;
        headline = 'Update available';
        subtitle = _ota.message.isNotEmpty
            ? _ota.message
            : 'Daqiao ${_ota.latestVersion} is ready to install.';
        break;
      case OtaUpdatePhase.installing:
        accent = scheme.primary;
        heroIcon = Icons.downloading_rounded;
        headline = 'Installing update';
        subtitle = _ota.message.isNotEmpty
            ? _ota.message
            : 'Downloading and verifying package...';
        break;
      case OtaUpdatePhase.upToDate:
      case OtaUpdatePhase.installed:
        accent = DaqiaoTheme.googleGreen;
        heroIcon = Icons.check_circle_outline_rounded;
        headline = 'Your device is up to date';
        subtitle = _ota.message.isNotEmpty
            ? _ota.message
            : 'You are running the latest Daqiao release.';
        break;
      case OtaUpdatePhase.error:
        accent = scheme.error;
        heroIcon = Icons.error_outline_rounded;
        headline = 'Update check failed';
        subtitle = _ota.message.isNotEmpty
            ? _ota.message
            : 'Check your network connection and try again.';
        break;
      case OtaUpdatePhase.idle:
        accent = scheme.primary;
        heroIcon = Icons.system_update_rounded;
        headline = 'System update';
        subtitle =
            'Check for new Daqiao releases without reflashing your SD card.';
        break;
    }

    final installedLabel = _ota.currentVersion.isNotEmpty
        ? _ota.currentVersion
        : 'Installed';
    final sizeLabel = _formatBytes(_ota.assetSizeBytes);

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        // Hero status card
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(
              color: phase == OtaUpdatePhase.available
                  ? scheme.primary.withValues(alpha: 0.45)
                  : scheme.outlineVariant.withValues(alpha: 0.30),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Center(
                      child: _ota.isBusy
                          ? SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.6,
                                color: accent,
                              ),
                            )
                          : Icon(heroIcon, color: accent, size: 28),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          headline,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _MetaPill(
                    icon: Icons.memory_rounded,
                    label: 'Current: $installedLabel',
                  ),
                  if (_ota.latestVersion.isNotEmpty &&
                      _ota.latestVersion != _ota.currentVersion)
                    _MetaPill(
                      icon: Icons.new_releases_outlined,
                      label: 'Latest: ${_ota.latestVersion}',
                      highlight: phase == OtaUpdatePhase.available,
                    ),
                  if (sizeLabel.isNotEmpty)
                    _MetaPill(
                      icon: Icons.download_outlined,
                      label: sizeLabel,
                    ),
                ],
              ),
              if (phase == OtaUpdatePhase.installing) ...[
                const SizedBox(height: 16),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    minHeight: 6,
                    color: scheme.primary,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  'Verifying SHA-256 checksum and updating services. Daqiao will restart automatically — your config, database, and models stay intact.',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (phase == OtaUpdatePhase.available &&
            _ota.releaseNotes.isNotEmpty) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: scheme.surfaceContainer,
              borderRadius: BorderRadius.circular(18),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "What's new in ${_ota.latestVersion}",
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  _ota.releaseNotes,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 16),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (phase == OtaUpdatePhase.available)
              FilledButton.icon(
                onPressed: _ota.isBusy
                    ? null
                    : () => widget.daemonService.installOtaUpdate(
                        tag: _ota.latestVersion,
                      ),
                icon: const Icon(Icons.download_rounded, size: 18),
                label: const Text('Download and install'),
              ),
            if (phase == OtaUpdatePhase.available)
              OutlinedButton.icon(
                onPressed: _ota.isBusy
                    ? null
                    : () => widget.daemonService.checkForOtaUpdate(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Check again'),
              )
            else
              FilledButton.icon(
                onPressed: _ota.isBusy
                    ? null
                    : () => widget.daemonService.checkForOtaUpdate(),
                icon: Icon(
                  phase == OtaUpdatePhase.error
                      ? Icons.refresh_rounded
                      : Icons.system_update_alt_rounded,
                  size: 18,
                ),
                label: Text(
                  phase == OtaUpdatePhase.error
                      ? 'Try again'
                      : 'Check for update',
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text(
          'Updates verify SHA-256 checksums and roll back automatically if a service fails to start.',
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

class _MetaPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool highlight;

  const _MetaPill({
    required this.icon,
    required this.label,
    this.highlight = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = highlight ? scheme.onPrimaryContainer : scheme.onSurfaceVariant;
    final bg = highlight
        ? scheme.primaryContainer
        : scheme.surfaceContainerHigh;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: fg),
          const SizedBox(width: 6),
          Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontWeight: highlight ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}
