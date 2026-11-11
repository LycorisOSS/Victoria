//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/daemon_client.dart';

class SmartHomeGridWidget extends StatefulWidget {
  final DaemonService daemonService;

  const SmartHomeGridWidget({super.key, required this.daemonService});

  @override
  State<SmartHomeGridWidget> createState() => _SmartHomeGridWidgetState();
}

class _SmartHomeGridWidgetState extends State<SmartHomeGridWidget> {
  late List<SmartHomeDeviceState> _devices;
  StreamSubscription<List<SmartHomeDeviceState>>? _deviceSubscription;

  @override
  void initState() {
    super.initState();
    _devices = widget.daemonService.devices;
    _deviceSubscription = widget.daemonService.deviceEvents.listen((devs) {
      if (mounted) {
        setState(() {
          _devices = devs;
        });
      }
    });
  }

  @override
  void dispose() {
    _deviceSubscription?.cancel();
    super.dispose();
  }

  IconData _iconForType(String type, {bool filled = false}) {
    switch (type.toLowerCase()) {
      case 'light':
        return filled
            ? Icons.lightbulb_rounded
            : Icons.lightbulb_outline_rounded;
      case 'climate':
        return filled ? Icons.ac_unit_rounded : Icons.ac_unit_outlined;
      case 'lock':
        return filled ? Icons.lock_rounded : Icons.lock_outline_rounded;
      case 'sensor':
        return Icons.thermostat_rounded;
      case 'switch':
        return filled ? Icons.toggle_on_rounded : Icons.toggle_off_outlined;
      case 'media':
        return filled ? Icons.speaker_rounded : Icons.speaker_outlined;
      default:
        return Icons.devices_other_rounded;
    }
  }

  String _statusFor(SmartHomeDeviceState device) {
    if (device.deviceType == 'sensor') {
      final unit = (device.attributes['unit_of_measurement'] ??
              device.attributes['unit'] ??
              '°C')
          .toString();
      return '${device.state}$unit';
    }
    if (device.deviceType == 'lock') {
      return device.state == 'locked' ? 'Locked' : 'Unlocked';
    }
    if (device.deviceType == 'light' && device.isOn) {
      final pct = device.attributes['brightness_pct'];
      if (pct is num) return '${pct.round()}%';
      final raw = device.attributes['brightness'];
      if (raw is num) return '${(raw / 255 * 100).round()}%';
    }
    return device.isOn ? 'On' : 'Off';
  }

  int _brightnessPercent(SmartHomeDeviceState device) {
    final pct = device.attributes['brightness_pct'];
    if (pct is num) return pct.round().clamp(1, 100).toInt();
    final raw = device.attributes['brightness'];
    if (raw is num) {
      return (raw / 255 * 100).round().clamp(1, 100).toInt();
    }
    return 100;
  }

  Future<void> _openLightControls(SmartHomeDeviceState device) async {
    var brightness = _brightnessPercent(device);

    await showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) {
        final sheetTheme = Theme.of(sheetContext);
        final sheetScheme = sheetTheme.colorScheme;

        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            void commit(int percent) {
              setSheetState(() => brightness = percent);
              widget.daemonService.setDeviceBrightness(device.id, percent);
            }

            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                device.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: sheetTheme.textTheme.titleLarge,
                              ),
                              Text(
                                device.room.isEmpty || device.room == 'general'
                                    ? 'Light'
                                    : 'Light · ${device.room}',
                                style: sheetTheme.textTheme.bodySmall?.copyWith(
                                  color: sheetScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          '$brightness%',
                          style: sheetTheme.textTheme.headlineSmall?.copyWith(
                            color: sheetScheme.primary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Slider(
                      value: brightness.toDouble(),
                      min: 1,
                      max: 100,
                      divisions: 99,
                      label: '$brightness%',
                      onChanged: (value) =>
                          setSheetState(() => brightness = value.round()),
                      onChangeEnd: (value) => widget.daemonService
                          .setDeviceBrightness(device.id, value.round()),
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final preset in const [25, 50, 75, 100])
                          ChoiceChip(
                            label: Text('$preset%'),
                            selected: brightness == preset,
                            onSelected: (_) => commit(preset),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final activeCount = _devices.where((device) => device.isOn).length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                'Devices',
                style: theme.textTheme.headlineSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(width: 10),
              if (_devices.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$activeCount active',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _devices.isEmpty
                ? _buildEmptyState(theme, scheme)
                : GridView.builder(
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 260,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 1.35,
                    ),
                    itemCount: _devices.length,
                    itemBuilder: (context, index) {
                      final device = _devices[index];
                      return _DeviceTile(
                        device: device,
                        icon: _iconForType(
                          device.deviceType,
                          // Locks read as engaged when locked, unlike the
                          // on/off polarity of every other device type.
                          filled: device.deviceType == 'lock'
                              ? device.state == 'locked'
                              : device.isOn,
                        ),
                        status: _statusFor(device),
                        onTap: device.deviceType == 'sensor'
                            ? null
                            : () =>
                                widget.daemonService.toggleDevice(device.id),
                        onOpenControls: device.deviceType == 'light'
                            ? () => _openLightControls(device)
                            : null,
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState(ThemeData theme, ColorScheme scheme) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.devices_other_outlined,
            size: 40,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: 12),
          Text(
            'No devices',
            style: theme.textTheme.titleMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Connect a provider in Setup.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: 0.7),
            ),
          ),
        ],
      ),
    );
  }
}

class _DeviceTile extends StatelessWidget {
  final SmartHomeDeviceState device;
  final IconData icon;
  final String status;
  final VoidCallback? onTap;
  final VoidCallback? onOpenControls;

  const _DeviceTile({
    required this.device,
    required this.icon,
    required this.status,
    this.onTap,
    this.onOpenControls,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isSensor = device.deviceType == 'sensor';
    final highlighted = device.isOn || isSensor;
    final background = isSensor
        ? scheme.tertiaryContainer
        : (device.isOn ? scheme.primaryContainer : scheme.surfaceContainerHigh);
    final foreground = isSensor
        ? scheme.onTertiaryContainer
        : (device.isOn ? scheme.onPrimaryContainer : scheme.onSurface);
    final secondary = isSensor
        ? scheme.onTertiaryContainer.withValues(alpha: 0.75)
        : (device.isOn
            ? scheme.onPrimaryContainer.withValues(alpha: 0.75)
            : scheme.onSurfaceVariant);
    final room = device.room == 'general' ? '' : device.room;

    return Semantics(
      button: onTap != null,
      toggled: device.isOn,
      label: '${device.name}, $status',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(24),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onOpenControls,
            borderRadius: BorderRadius.circular(24),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: foreground.withValues(alpha: 0.12),
                        ),
                        child: Icon(icon, size: 22, color: foreground),
                      ),
                      const Spacer(),
                      if (onOpenControls != null)
                        IconButton(
                          onPressed: onOpenControls,
                          icon: const Icon(Icons.tune_rounded, size: 17),
                          color: secondary,
                          tooltip: 'Brightness',
                          visualDensity: VisualDensity.compact,
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 30,
                            minHeight: 30,
                          ),
                        ),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: highlighted ? foreground : Colors.transparent,
                          border: highlighted
                              ? null
                              : Border.all(color: scheme.outlineVariant),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall?.copyWith(
                          color: foreground,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        room.isEmpty ? status : '$status · $room',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: secondary,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
