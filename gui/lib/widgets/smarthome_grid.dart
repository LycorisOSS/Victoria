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

  IconData _iconForType(String type) {
    switch (type.toLowerCase()) {
      case 'light':
        return Icons.lightbulb_outline_rounded;
      case 'climate':
        return Icons.ac_unit_rounded;
      case 'lock':
        return Icons.lock_outline_rounded;
      case 'sensor':
        return Icons.thermostat_rounded;
      default:
        return Icons.toggle_on_outlined;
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
    return device.isOn ? 'On' : 'Off';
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
                      return _DeviceTile(
                        device: _devices[index],
                        icon: _iconForType(_devices[index].deviceType),
                        status: _statusFor(_devices[index]),
                        onTap: _devices[index].deviceType == 'sensor'
                            ? null
                            : () => widget.daemonService
                                .toggleDevice(_devices[index].id),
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
            color: scheme.onSurfaceVariant.withOpacity(0.6),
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
              color: scheme.onSurfaceVariant.withOpacity(0.7),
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

  const _DeviceTile({
    required this.device,
    required this.icon,
    required this.status,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isSensor = device.deviceType == 'sensor';
    final highlighted = device.isOn || isSensor;
    final background = isSensor
        ? scheme.tertiaryContainer
        : (device.isOn
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest.withOpacity(0.55));
    final foreground = isSensor
        ? scheme.onTertiaryContainer
        : (device.isOn ? scheme.onPrimaryContainer : scheme.onSurface);
    final secondary = isSensor
        ? scheme.onTertiaryContainer.withOpacity(0.75)
        : (device.isOn
            ? scheme.onPrimaryContainer.withOpacity(0.75)
            : scheme.onSurfaceVariant);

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
                          color: foreground.withOpacity(0.12),
                        ),
                        child: Icon(icon, size: 22, color: foreground),
                      ),
                      const Spacer(),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: highlighted
                              ? foreground
                              : Colors.transparent,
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
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        status,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: secondary,
                          fontWeight: FontWeight.w500,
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
