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
        return Icons.lightbulb_outline;
      case 'climate':
        return Icons.ac_unit;
      case 'lock':
        return Icons.lock_outline;
      case 'sensor':
        return Icons.thermostat;
      default:
        return Icons.toggle_on_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16.0, vertical: 8.0),
      child: Column(
        children: [
          if (_devices.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF34A853).withOpacity(0.15),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: const Color(0xFF34A853).withOpacity(0.4),
                    ),
                  ),
                  child: Text(
                    '${_devices.where((d) => d.isOn).length} Active',
                    style: const TextStyle(
                      color: Color(0xFF34A853),
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          const SizedBox(height: 8),
          Expanded(
            child: _devices.isEmpty
                ? Center(
                    child: Text(
                      'Unconfigured',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.4),
                        fontSize: 13,
                      ),
                    ),
                  )
                : GridView.builder(
              physics: const BouncingScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.4,
              ),
              itemCount: _devices.length,
              itemBuilder: (context, idx) {
                final dev = _devices[idx];
                final active = dev.isOn;
                return GestureDetector(
                  onTap: () {
                    widget.daemonService.toggleDevice(dev.id);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: active
                          ? const Color(0xFF4285F4).withOpacity(0.2)
                          : const Color(0xFF1E1E1E),
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: active
                            ? const Color(0xFF4285F4)
                            : Colors.white.withOpacity(0.08),
                        width: active ? 1.5 : 1.0,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Icon(
                              _iconForType(dev.deviceType),
                              color: active
                                  ? const Color(0xFF4285F4)
                                  : Colors.white.withOpacity(0.5),
                              size: 20,
                            ),
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: active
                                    ? const Color(0xFF34A853)
                                    : Colors.transparent,
                              ),
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              dev.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              dev.deviceType == 'sensor'
                                  ? '${dev.state}°C'
                                  : (active ? 'ON' : 'OFF'),
                              style: TextStyle(
                                color: active
                                    ? const Color(0xFF4285F4)
                                    : Colors.white.withOpacity(0.4),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
