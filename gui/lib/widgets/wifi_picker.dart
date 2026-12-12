//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

import 'package:flutter/material.dart';

import '../services/wifi_service.dart';

IconData wifiSignalIcon(int signal) {
  if (signal >= 75) return Icons.signal_wifi_4_bar;
  if (signal >= 40) return Icons.wifi;
  return Icons.signal_wifi_0_bar;
}

class WifiPickerSheet extends StatefulWidget {
  const WifiPickerSheet({super.key});

  static Future<void> show(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (_) => const WifiPickerSheet(),
    );
  }

  @override
  State<WifiPickerSheet> createState() => _WifiPickerSheetState();
}

class _WifiPickerSheetState extends State<WifiPickerSheet> {
  List<WifiNetwork> _networks = const [];
  bool _scanning = false;
  bool _connecting = false;
  String? _status;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _scan();
  }

  Future<void> _scan() async {
    if (!WifiService.isSupported) {
      setState(() {
        _status = 'Wi-Fi tools are not available on this device.';
        _isError = true;
      });
      return;
    }
    setState(() {
      _scanning = true;
      _status = null;
      _isError = false;
    });
    final status = await WifiService.checkStatus();
    if (!mounted) return;
    if (!status.hasNetworkManager) {
      setState(() {
        _scanning = false;
        _networks = const [];
        _status = status.summary;
        _isError = !status.isOnline;
      });
      return;
    }
    final hasAdapter = await WifiService.hasWifiAdapter();
    final networks = hasAdapter ? await WifiService.scan() : <WifiNetwork>[];
    if (!mounted) return;
    setState(() {
      _scanning = false;
      _networks = networks;
      if (!hasAdapter) {
        _status = 'No Wi-Fi adapter found.';
        _isError = true;
      } else if (networks.isEmpty) {
        _status = status.isOnline ? status.summary : 'No networks found';
      }
    });
  }

  Future<void> _connect(WifiNetwork network, {String password = ''}) async {
    if (_connecting) return;
    setState(() {
      _connecting = true;
      _status = 'Connecting to ${network.ssid}...';
      _isError = false;
    });
    final error = await WifiService.connect(
      network.ssid,
      password,
      security: network.security,
    );
    if (!mounted) return;
    setState(() {
      _connecting = false;
      _status = error ?? 'Connected to ${network.ssid}';
      _isError = error != null;
    });
    if (error == null) {
      await _scan();
    }
  }

  Future<void> _select(WifiNetwork network) async {
    if (_connecting) return;
    if (network.isOpen) {
      await _connect(network);
      return;
    }
    final password = await _askPassword(network);
    if (password == null) return;
    await _connect(network, password: password);
  }

  Future<String?> _askPassword(WifiNetwork network) {
    return showDialog<String>(
      context: context,
      builder: (_) => _WifiPasswordDialog(network: network),
    );
  }

  Widget _buildNetworkList(ThemeData theme, ColorScheme scheme) {
    if (!WifiService.isSupported) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            'Wi-Fi tools are not available on this device.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ),
      );
    }
    if (_networks.isEmpty) {
      return Center(
        child: Text(
          _scanning ? 'Scanning for networks...' : 'No networks',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
      itemCount: _networks.length,
      itemBuilder: (context, index) {
        final network = _networks[index];
        return ListTile(
          leading: Icon(
            wifiSignalIcon(network.signal),
            color: network.inUse ? scheme.primary : scheme.onSurfaceVariant,
          ),
          title: Text(
            network.ssid,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          subtitle: Text(
            network.inUse ? 'Connected' : (network.isOpen ? 'Open' : 'Secured'),
          ),
          trailing: network.isOpen
              ? null
              : Icon(
                  Icons.lock_outline,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
          onTap: _connecting ? null : () => _select(network),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final height = MediaQuery.sizeOf(context).height * 0.72;

    return SizedBox(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
            child: Row(
              children: [
                Icon(Icons.wifi, color: scheme.primary),
                const SizedBox(width: 12),
                Expanded(
                  child: Text('Wi-Fi', style: theme.textTheme.titleLarge),
                ),
                IconButton.filledTonal(
                  tooltip: 'Scan',
                  onPressed: _scanning ? null : _scan,
                  icon: _scanning
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.refresh),
                ),
              ],
            ),
          ),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                children: [
                  if (_connecting) ...[
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Text(
                      _status!,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: _isError
                            ? scheme.error
                            : scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Expanded(child: _buildNetworkList(theme, scheme)),
        ],
      ),
    );
  }
}

class _WifiPasswordDialog extends StatefulWidget {
  final WifiNetwork network;

  const _WifiPasswordDialog({required this.network});

  @override
  State<_WifiPasswordDialog> createState() => _WifiPasswordDialogState();
}

class _WifiPasswordDialogState extends State<_WifiPasswordDialog> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      icon: const Icon(Icons.lock_outline),
      title: Text(widget.network.ssid),
      content: TextField(
        controller: _controller,
        autofocus: true,
        obscureText: true,
        decoration: const InputDecoration(labelText: 'Password'),
        onSubmitted: (value) {
          if (!widget.network.isOpen && value.isEmpty) return;
          Navigator.of(context).pop(value);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (!widget.network.isOpen && _controller.text.isEmpty) return;
            Navigator.of(context).pop(_controller.text);
          },
          child: const Text('Connect'),
        ),
      ],
    );
  }
}
