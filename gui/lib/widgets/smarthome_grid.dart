//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/app_strings.dart';
import '../services/daemon_client.dart';
import 'spotify.dart';

class SmartHomeGridWidget extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback? onOpenSpotify;

  const SmartHomeGridWidget({
    super.key,
    required this.daemonService,
    this.onOpenSpotify,
  });

  @override
  State<SmartHomeGridWidget> createState() => _SmartHomeGridWidgetState();
}

class _SmartHomeGridWidgetState extends State<SmartHomeGridWidget> {
  late List<SmartHomeDeviceState> _devices;
  StreamSubscription<List<SmartHomeDeviceState>>? _deviceSubscription;
  String _selectedRoom = 'all';

  @override
  void initState() {
    super.initState();
    _devices = widget.daemonService.devices;
    _deviceSubscription = widget.daemonService.deviceEvents.listen((devs) {
      if (mounted) {
        setState(() {
          _devices = devs;
          if (_selectedRoom != 'all' && !_rooms.contains(_selectedRoom)) {
            _selectedRoom = 'all';
          }
        });
      }
    });
  }

  List<String> get _rooms {
    final rooms = <String>{};
    for (final device in _devices) {
      final room = device.room.trim();
      if (room.isNotEmpty && room != 'general') rooms.add(room);
    }
    return rooms.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  List<SmartHomeDeviceState> get _visibleDevices {
    if (_selectedRoom == 'all') return _devices;
    return _devices.where((device) => device.room == _selectedRoom).toList();
  }

  String get _greeting {
    final hour = DateTime.now().hour;
    final language = widget.daemonService.language;
    final base = switch (language) {
      'vi-VN' =>
        hour < 12
            ? 'Chào buổi sáng'
            : (hour < 18 ? 'Chào buổi chiều' : 'Chào buổi tối'),
      'ja-JP' => hour < 12 ? 'おはようございます' : (hour < 18 ? 'こんにちは' : 'こんばんは'),
      _ =>
        hour < 12
            ? 'Good morning'
            : (hour < 18 ? 'Good afternoon' : 'Good evening'),
    };
    final name = widget.daemonService.userName;
    return name != null && name.isNotEmpty ? '$base, $name' : base;
  }

  String _roomLabel(String room) {
    final text = room.replaceAll('_', ' ').trim();
    if (text.isEmpty) return room;
    return text[0].toUpperCase() + text.substring(1);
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
      case 'fan':
        return Icons.air_rounded;
      case 'cover':
        return Icons.window_rounded;
      case 'media':
      case 'media_player':
        return filled ? Icons.speaker_rounded : Icons.speaker_outlined;
      default:
        return Icons.devices_other_rounded;
    }
  }

  String _statusFor(SmartHomeDeviceState device) {
    if (device.deviceType == 'sensor') {
      final unit =
          (device.attributes['unit_of_measurement'] ??
                  device.attributes['unit'] ??
                  '°C')
              .toString();
      return '${device.state}$unit';
    }
    if (device.deviceType == 'lock') {
      return device.state == 'locked' ? 'Locked' : 'Unlocked';
    }
    if (device.deviceType == 'cover') {
      return device.state == 'open' ? 'Open' : 'Closed';
    }
    if (device.deviceType == 'climate') {
      final current = device.attributes['current_temperature'];
      final target = device.attributes['temperature'];
      if (current is num && target is num) {
        return '${current.round()}° · ${target.round()}°';
      }
      if (current is num) return '${current.round()}°';
      if (target is num) return '${target.round()}°';
    }
    if (device.deviceType == 'light' && device.isOn) {
      final pct = device.attributes['brightness_pct'];
      if (pct is num) return '${pct.round()}%';
      final raw = device.attributes['brightness'];
      if (raw is num) return '${(raw / 255 * 100).round()}%';
    }
    if (device.deviceType == 'fan' && device.isOn) {
      final pct = device.attributes['percentage'];
      if (pct is num) return '${pct.round()}%';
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
      isScrollControlled: true,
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
              child: SingleChildScrollView(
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
    final rooms = _rooms;
    final devices = _visibleDevices;
    final activeCount = devices.where((device) => device.isOn).length;
    final media = widget.daemonService.currentMedia;

    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 8, 28, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _greeting,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$activeCount active · ${devices.length} devices',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scheme.primaryContainer,
                ),
                child: Icon(
                  Icons.home_rounded,
                  size: 22,
                  color: scheme.onPrimaryContainer,
                ),
              ),
            ],
          ),
          if (media.isConfigured) ...[
            const SizedBox(height: 12),
            SpotifyHomeWidget(
              daemonService: widget.daemonService,
              onTap: widget.onOpenSpotify ?? () {},
            ),
          ],
          if (rooms.isNotEmpty) ...[
            const SizedBox(height: 12),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: rooms.length + 1,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (context, index) {
                  final room = index == 0 ? 'all' : rooms[index - 1];
                  return ChoiceChip(
                    label: Text(
                      room == 'all'
                          ? AppStrings.get(
                              widget.daemonService.language,
                              'room_all',
                              fallback: 'All',
                            )
                          : _roomLabel(room),
                    ),
                    selected: _selectedRoom == room,
                    onSelected: (_) => setState(() => _selectedRoom = room),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: devices.isEmpty
                ? _buildEmptyState(theme, scheme, filtered: _devices.isNotEmpty)
                : GridView.builder(
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                          maxCrossAxisExtent: 240,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                          mainAxisExtent: 128,
                        ),
                    itemCount: devices.length,
                    itemBuilder: (context, index) {
                      final device = devices[index];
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

  Widget _buildEmptyState(
    ThemeData theme,
    ColorScheme scheme, {
    bool filtered = false,
  }) {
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
            filtered
                ? AppStrings.get(
                    widget.daemonService.language,
                    'no_devices_room',
                    fallback: 'No devices in this room',
                  )
                : AppStrings.get(
                    widget.daemonService.language,
                    'no_devices',
                    fallback: 'No devices',
                  ),
            style: theme.textTheme.titleMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            filtered
                ? AppStrings.get(
                    widget.daemonService.language,
                    'pick_other_room',
                    fallback: 'Pick another room or All.',
                  )
                : AppStrings.get(
                    widget.daemonService.language,
                    'connect_provider_setup',
                    fallback: 'Connect a provider in Setup.',
                  ),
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
    final highlighted =
        isSensor ||
        (device.deviceType == 'lock' ? device.state == 'locked' : device.isOn);
    Color background;
    Color foreground;
    if (isSensor) {
      background = scheme.tertiaryContainer;
      foreground = scheme.onTertiaryContainer;
    } else if (device.deviceType == 'light') {
      background = highlighted
          ? scheme.tertiaryContainer
          : scheme.surfaceContainerHigh;
      foreground = highlighted ? scheme.onTertiaryContainer : scheme.onSurface;
    } else if (device.deviceType == 'climate') {
      background = highlighted
          ? scheme.secondaryContainer
          : scheme.surfaceContainerHigh;
      foreground = highlighted ? scheme.onSecondaryContainer : scheme.onSurface;
    } else if (device.deviceType == 'lock') {
      final locked = device.state == 'locked';
      background = locked
          ? scheme.primaryContainer
          : scheme.surfaceContainerHigh;
      foreground = locked ? scheme.onPrimaryContainer : scheme.onSurface;
    } else {
      background = highlighted
          ? scheme.primaryContainer
          : scheme.surfaceContainerHigh;
      foreground = highlighted ? scheme.onPrimaryContainer : scheme.onSurface;
    }
    final secondary = highlighted
        ? foreground.withValues(alpha: 0.75)
        : scheme.onSurfaceVariant;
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
