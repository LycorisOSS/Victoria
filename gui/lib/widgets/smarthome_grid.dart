//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../models/assistant_state.dart';
import '../services/app_strings.dart';
import '../services/daemon_client.dart';

class SmartHomeGridWidget extends StatefulWidget {
  final DaemonService daemonService;
  final VoidCallback? onOpenSpotify;
  final VoidCallback? onOpenKodi;
  final VoidCallback? onOpenTimers;
  final VoidCallback? onOpenDocuments;
  final VoidCallback? onOpenSettings;

  const SmartHomeGridWidget({
    super.key,
    required this.daemonService,
    this.onOpenSpotify,
    this.onOpenKodi,
    this.onOpenTimers,
    this.onOpenDocuments,
    this.onOpenSettings,
  });

  @override
  State<SmartHomeGridWidget> createState() => _SmartHomeGridWidgetState();
}

class _SmartHomeGridWidgetState extends State<SmartHomeGridWidget> {
  late List<SmartHomeDeviceState> _devices;
  late MediaState _media;
  StreamSubscription<List<SmartHomeDeviceState>>? _deviceSubscription;
  StreamSubscription<MediaState>? _mediaSubscription;
  String _selectedRoom = 'all';

  @override
  void initState() {
    super.initState();
    _devices = widget.daemonService.devices;
    _media = widget.daemonService.currentMedia;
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
    _mediaSubscription = widget.daemonService.mediaEvents.listen((media) {
      if (mounted) setState(() => _media = media);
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
      'vi-VN' => hour < 12
          ? 'Chào buổi sáng'
          : (hour < 18 ? 'Chào buổi chiều' : 'Chào buổi tối'),
      'ja-JP' => hour < 12
          ? 'おはようございます'
          : (hour < 18 ? 'こんにちは' : 'こんばんは'),
      _ => hour < 12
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
    _mediaSubscription?.cancel();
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
      final unit = (device.attributes['unit_of_measurement'] ??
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
    final rooms = _rooms;
    final devices = _visibleDevices;
    final activeCount = devices.where((device) => device.isOn).length;
    final media = _media;
    final hasActiveTrack = media.isConfigured &&
        media.title != 'No Media Playing' &&
        media.title.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _greeting,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        fontWeight: FontWeight.w300,
                        letterSpacing: -0.5,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$activeCount ACTIVE · ${devices.length} DEVICES',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        letterSpacing: 1.1,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 104,
            child: ListView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              children: [
                if (media.isConfigured) ...[
                  _MetroAppTile(
                    width: 248,
                    color: hasActiveTrack
                        ? const Color(0xFF15803D)
                        : const Color(0xFF1DB954),
                    foreground: hasActiveTrack ? Colors.white : Colors.black,
                    icon: Icons.music_note_rounded,
                    title: hasActiveTrack ? media.title : 'Spotify',
                    subtitle: hasActiveTrack
                        ? (media.artist.isNotEmpty
                            ? media.artist
                            : 'Playing')
                        : 'Tap to browse',
                    imageUrl: media.albumArtUrl,
                    onTap: widget.onOpenSpotify ?? () {},
                  ),
                  const SizedBox(width: 8),
                ],
                if (widget.onOpenKodi != null) ...[
                  _MetroAppTile(
                    width: 144,
                    color: const Color(0xFF0E7490),
                    foreground: Colors.white,
                    icon: Icons.tv_rounded,
                    title: 'Kodi',
                    subtitle: 'Media center',
                    onTap: widget.onOpenKodi!,
                  ),
                  const SizedBox(width: 8),
                ],
                if (widget.onOpenTimers != null) ...[
                  _MetroAppTile(
                    width: 124,
                    color: const Color(0xFF0078D7),
                    foreground: Colors.white,
                    icon: Icons.alarm_rounded,
                    title: 'Timers',
                    onTap: widget.onOpenTimers!,
                  ),
                  const SizedBox(width: 8),
                ],
                if (widget.onOpenDocuments != null) ...[
                  _MetroAppTile(
                    width: 124,
                    color: const Color(0xFF5B21B6),
                    foreground: Colors.white,
                    icon: Icons.description_outlined,
                    title: 'Documents',
                    onTap: widget.onOpenDocuments!,
                  ),
                  const SizedBox(width: 8),
                ],
                if (widget.onOpenSettings != null)
                  _MetroAppTile(
                    width: 124,
                    color: const Color(0xFF262930),
                    foreground: Colors.white,
                    icon: Icons.settings_outlined,
                    title: 'Settings',
                    onTap: widget.onOpenSettings!,
                  ),
              ],
            ),
          ),
          if (rooms.isNotEmpty) ...[
            const SizedBox(height: 14),
            SizedBox(
              height: 36,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: rooms.length + 1,
                separatorBuilder: (_, __) => const SizedBox(width: 18),
                itemBuilder: (context, index) {
                  final room = index == 0 ? 'all' : rooms[index - 1];
                  final selected = _selectedRoom == room;
                  final label = room == 'all'
                      ? AppStrings.get(
                          widget.daemonService.language,
                          'room_all',
                          fallback: 'All',
                        )
                      : _roomLabel(room);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => setState(() => _selectedRoom = room),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          label.toUpperCase(),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: selected
                                ? Colors.white
                                : scheme.onSurfaceVariant,
                            fontWeight: selected
                                ? FontWeight.w700
                                : FontWeight.w500,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Container(
                          height: 2,
                          width: selected ? 28 : 0,
                          color: const Color(0xFF0078D7),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
          const SizedBox(height: 12),
          Expanded(
            child: devices.isEmpty
                ? _buildEmptyState(
                    theme,
                    scheme,
                    filtered: _devices.isNotEmpty,
                  )
                : GridView.builder(
                    padding: EdgeInsets.zero,
                    physics: const BouncingScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 230,
                      crossAxisSpacing: 8,
                      mainAxisSpacing: 8,
                      childAspectRatio: 1.35,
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
    final highlighted = isSensor ||
        (device.deviceType == 'lock'
            ? device.state == 'locked'
            : device.isOn);
    Color background;
    Color foreground;
    if (isSensor) {
      background = const Color(0xFF4C1D95);
      foreground = Colors.white;
    } else if (device.deviceType == 'light') {
      background =
          highlighted ? const Color(0xFFD97706) : const Color(0xFF1B1E24);
      foreground = Colors.white;
    } else if (device.deviceType == 'climate') {
      background =
          highlighted ? const Color(0xFF0E7490) : const Color(0xFF1B1E24);
      foreground = Colors.white;
    } else if (device.deviceType == 'lock') {
      final locked = device.state == 'locked';
      background =
          locked ? const Color(0xFF047857) : const Color(0xFF1B1E24);
      foreground = Colors.white;
    } else {
      background =
          highlighted ? const Color(0xFF0078D7) : const Color(0xFF1B1E24);
      foreground = Colors.white;
    }
    final secondary = highlighted
        ? foreground.withValues(alpha: 0.85)
        : scheme.onSurfaceVariant;
    final room = device.room == 'general' ? '' : device.room;

    return Semantics(
      button: onTap != null,
      toggled: device.isOn,
      label: '${device.name}, $status',
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(2),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            onLongPress: onOpenControls,
            borderRadius: BorderRadius.circular(2),
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Icon(icon, size: 28, color: foreground),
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
                      Text(
                        status.toUpperCase(),
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: secondary,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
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
                      if (room.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          room,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: secondary,
                          ),
                        ),
                      ],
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

class _MetroAppTile extends StatelessWidget {
  final double width;
  final Color color;
  final Color foreground;
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? imageUrl;
  final VoidCallback onTap;

  const _MetroAppTile({
    required this.width,
    required this.color,
    required this.foreground,
    required this.icon,
    required this.title,
    this.subtitle,
    this.imageUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: width,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(2),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (imageUrl != null && imageUrl!.isNotEmpty)
                Opacity(
                  opacity: 0.28,
                  child: Image.network(
                    imageUrl!,
                    fit: BoxFit.cover,
                    cacheWidth: 256,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Icon(icon, size: 26, color: foreground),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            color: foreground,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (subtitle != null && subtitle!.isNotEmpty)
                          Text(
                            subtitle!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelSmall?.copyWith(
                              color: foreground.withValues(alpha: 0.8),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
