//
// SPDX-FileCopyrightText: LycorisOSS
// SPDX-License-Identifier: Apache-2.0
//

part of 'setup_wizard.dart';

extension _SettingsConnectivityExtension on _SetupWizardWidgetState {
  Widget _buildWifiStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (!WifiService.isSupported) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Wi-Fi',
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Network scanning is not available on this device.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 14),
          _buildSurfaceCard(
            scheme,
            child: Text(
              'Preconfigure Wi-Fi with the image builder, or run nmcli on '
              'the appliance.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 360;
        final listBox = _wifiNetworks.isEmpty
            ? Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: Text(
                    _isScanningWifi
                        ? 'Scanning for networks...'
                        : 'No networks',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            : ListView.builder(
                padding: EdgeInsets.zero,
                itemCount: _wifiNetworks.length,
                itemBuilder: (context, index) {
                  final network = _wifiNetworks[index];
                  final connected = network.inUse ||
                      (_connectedWifiSsid != null &&
                          _connectedWifiSsid == network.ssid);
                  final selected = _selectedWifi?.ssid == network.ssid;
                  final highlighted = connected || selected;
                  final radius = BorderRadius.only(
                    topLeft: Radius.circular(index == 0 ? 20 : 6),
                    topRight: Radius.circular(index == 0 ? 20 : 6),
                    bottomLeft: Radius.circular(
                      index == _wifiNetworks.length - 1 ? 20 : 6,
                    ),
                    bottomRight: Radius.circular(
                      index == _wifiNetworks.length - 1 ? 20 : 6,
                    ),
                  );
                  return Padding(
                    padding: EdgeInsets.only(
                      bottom: index == _wifiNetworks.length - 1 ? 0 : 2,
                    ),
                    child: Material(
                      color: highlighted
                          ? scheme.secondaryContainer
                          : scheme.surfaceContainer,
                      borderRadius: radius,
                      clipBehavior: Clip.antiAlias,
                      child: InkWell(
                        onTap: () async {
                          _selectWifi(network);
                          if (widget.settingsMode && !connected) {
                            var confirmed = true;
                            if (!network.isOpen) {
                              confirmed = await _openEditPreferenceDialog(
                                controller: _wifiPasswordController,
                                title: network.ssid,
                                hint: 'Wi-Fi password',
                                obscureText: true,
                              );
                            }
                            if (mounted &&
                                confirmed &&
                                (network.isOpen ||
                                    _wifiPasswordController.text.isNotEmpty)) {
                              _connectWifi();
                            }
                          }
                        },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 18,
                            vertical: 14,
                          ),
                          child: Row(
                            children: [
                              Icon(
                                wifiSignalIcon(network.signal),
                                size: 20,
                                color: highlighted
                                    ? scheme.onSecondaryContainer
                                    : scheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      network.ssid,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style:
                                          theme.textTheme.titleSmall?.copyWith(
                                        color: highlighted
                                            ? scheme.onSecondaryContainer
                                            : scheme.onSurface,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    Text(
                                      connected
                                          ? 'Connected • ${network.isOpen ? 'Open' : 'Secured'}'
                                          : (network.isOpen
                                              ? 'Open'
                                              : 'Secured'),
                                      style:
                                          theme.textTheme.bodySmall?.copyWith(
                                        color: highlighted
                                            ? scheme.onSecondaryContainer
                                                .withValues(alpha: 0.78)
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (connected) ...[
                                TextButton(
                                  onPressed: _isForgettingWifi
                                      ? null
                                      : () => _forgetWifi(network.ssid),
                                  child: const Text('Forget'),
                                ),
                                const SizedBox(width: 4),
                                Icon(
                                  Icons.check_circle,
                                  size: 20,
                                  color: scheme.onSecondaryContainer,
                                ),
                              ] else if (selected)
                                Icon(
                                  Icons.check_circle,
                                  size: 20,
                                  color: scheme.onSecondaryContainer,
                                )
                              else if (!network.isOpen)
                                Icon(
                                  Icons.lock_outline,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );

        final headerCard = Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Nearby networks',
                      style: theme.textTheme.titleSmall?.copyWith(
                        color: scheme.onSurface,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _wifiStatus ?? 'Tap Scan to list nearby networks.',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color:
                            _wifiError ? scheme.error : scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              FilledButton.tonalIcon(
                onPressed: _isScanningWifi ? null : _scanWifi,
                icon: _isScanningWifi
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_isScanningWifi ? 'Scanning' : 'Scan'),
              ),
            ],
          ),
        );

        final selectedControls = (!widget.settingsMode && _selectedWifi != null)
            ? <Widget>[
                const SizedBox(height: 8),
                if (!_selectedWifi!.isOpen)
                  _buildInputField(
                    controller: _wifiPasswordController,
                    label: 'Password',
                    obscureText: true,
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: _isConnectingWifi ? null : _connectWifi,
                  icon: _isConnectingWifi
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi, size: 18),
                  label: Text(_isConnectingWifi ? 'Connecting' : 'Connect'),
                ),
              ]
            : const <Widget>[];

        if (compact) {
          return SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Wi-Fi',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Connect the appliance to a network.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 10),
                headerCard,
                const SizedBox(height: 12),
                SizedBox(height: 120, child: listBox),
                ...selectedControls,
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Wi-Fi',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Connect the appliance to a network.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 10),
            headerCard,
            const SizedBox(height: 12),
            Expanded(child: listBox),
            ...selectedControls,
          ],
        );
      },
    );
  }

  Widget _buildConnectivityStep() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    if (_connectivitySubmenu == 'wifi') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => _updateUi(() => _connectivitySubmenu = null),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back to Connectivity',
              ),
              const SizedBox(width: 12),
              Text(
                'Wi-Fi',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            child: SwitchListTile(
              value: _wifiEnabled && !_airplaneMode,
              onChanged: _airplaneMode ? null : _toggleWifi,
              title: const Text('Use Wi-Fi'),
              subtitle: Text(
                _airplaneMode
                    ? 'Disabled while Airplane mode is on'
                    : (_wifiEnabled ? 'On' : 'Off'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          if (_wifiEnabled && !_airplaneMode)
            Expanded(child: _buildWifiStep())
          else
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Center(
                  child: Text(
                    _airplaneMode
                        ? 'Turn off Airplane mode to use Wi-Fi'
                        : 'Turn on Wi-Fi to see available networks',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }

    if (_connectivitySubmenu == 'bluetooth') {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                onPressed: () => _updateUi(() => _connectivitySubmenu = null),
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back to Connectivity',
              ),
              const SizedBox(width: 12),
              Text(
                'Bluetooth',
                style: theme.textTheme.titleLarge?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed:
                    (_airplaneMode || !_bluetoothEnabled || _isScanningBt)
                        ? null
                        : _scanBluetooth,
                icon: _isScanningBt
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh, size: 18),
                label: Text(_isScanningBt ? 'Scanning' : 'Refresh'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Material(
            color: scheme.surfaceContainer,
            borderRadius: BorderRadius.circular(20),
            child: SwitchListTile(
              value: _bluetoothEnabled && !_airplaneMode,
              onChanged: _airplaneMode ? null : _toggleBluetooth,
              title: const Text('Use Bluetooth'),
              subtitle: Text(
                _airplaneMode
                    ? 'Disabled while Airplane mode is on'
                    : (_bluetoothEnabled ? 'On' : 'Off'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Expanded(
            child: (!_bluetoothEnabled || _airplaneMode)
                ? Container(
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainer,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Center(
                      child: Text(
                        _airplaneMode
                            ? 'Turn off Airplane mode to use Bluetooth'
                            : 'Turn on Bluetooth to manage devices',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  )
                : _btDevices.isEmpty
                    ? Container(
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Center(
                          child: Text(
                            _isScanningBt
                                ? 'Scanning Bluetooth devices...'
                                : (_btError ?? 'No Bluetooth devices found'),
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: _btError != null
                                  ? scheme.error
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                    : ListView.builder(
                        physics: const BouncingScrollPhysics(
                          parent: AlwaysScrollableScrollPhysics(),
                        ),
                        itemCount: _btDevices.length,
                        itemBuilder: (context, idx) {
                          final dev = _btDevices[idx];
                          final radius = BorderRadius.only(
                            topLeft: Radius.circular(idx == 0 ? 20 : 6),
                            topRight: Radius.circular(idx == 0 ? 20 : 6),
                            bottomLeft: Radius.circular(
                              idx == _btDevices.length - 1 ? 20 : 6,
                            ),
                            bottomRight: Radius.circular(
                              idx == _btDevices.length - 1 ? 20 : 6,
                            ),
                          );
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom: idx == _btDevices.length - 1 ? 0 : 2,
                            ),
                            child: Material(
                              color: dev.connected
                                  ? scheme.secondaryContainer
                                  : scheme.surfaceContainer,
                              borderRadius: radius,
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: () =>
                                    _toggleBtConnect(dev.mac, dev.connected),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 18,
                                    vertical: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        dev.connected
                                            ? Icons.bluetooth_connected_rounded
                                            : Icons.bluetooth_rounded,
                                        color: dev.connected
                                            ? scheme.onSecondaryContainer
                                            : scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              dev.name,
                                              style: theme.textTheme.titleSmall
                                                  ?.copyWith(
                                                color: dev.connected
                                                    ? scheme
                                                        .onSecondaryContainer
                                                    : scheme.onSurface,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            Text(
                                              dev.connected
                                                  ? 'Connected • ${dev.mac}'
                                                  : dev.mac,
                                              style: theme.textTheme.bodySmall
                                                  ?.copyWith(
                                                color: dev.connected
                                                    ? scheme
                                                        .onSecondaryContainer
                                                        .withValues(
                                                        alpha: 0.78,
                                                      )
                                                    : scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      );
    }

    Widget buildToggleRow({
      required IconData icon,
      required String title,
      required String subtitle,
      required bool value,
      required ValueChanged<bool>? onChanged,
      VoidCallback? onTapTitle,
      required BorderRadius radius,
    }) {
      return Material(
        color: scheme.surfaceContainer,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTapTitle,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 22, color: scheme.onSurfaceVariant),
                const SizedBox(width: 16),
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
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onTapTitle != null) ...[
                  Container(
                    width: 1,
                    height: 28,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                    color: scheme.outlineVariant.withValues(alpha: 0.45),
                  ),
                ],
                Switch(value: value, onChanged: onChanged),
              ],
            ),
          ),
        ),
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      padding: const EdgeInsets.only(bottom: 24),
      children: [
        buildToggleRow(
          icon: Icons.wifi_rounded,
          title: _s('wifi', 'Wi-Fi'),
          subtitle: _airplaneMode
              ? _s('disabled_by_airplane', 'Disabled by Airplane mode')
              : (_wifiEnabled
                  ? (_connectedWifiSsid != null
                      ? 'Connected • $_connectedWifiSsid'
                      : (_selectedWifi?.ssid ??
                          _s(
                            'on_tap_configure',
                            'On • Tap to configure',
                          )))
                  : _s('state_off', 'Off')),
          value: _wifiEnabled && !_airplaneMode,
          onChanged: _airplaneMode ? null : _toggleWifi,
          onTapTitle: () {
            _updateUi(() => _connectivitySubmenu = 'wifi');
            if (_wifiEnabled && !_airplaneMode && _wifiNetworks.isEmpty) {
              _scanWifi();
            }
          },
          radius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
            bottomRight: Radius.circular(6),
          ),
        ),
        const SizedBox(height: 2),
        buildToggleRow(
          icon: Icons.bluetooth_rounded,
          title: _s('bluetooth', 'Bluetooth'),
          subtitle: _airplaneMode
              ? _s('disabled_by_airplane', 'Disabled by Airplane mode')
              : (_bluetoothEnabled
                  ? _s('on_tap_manage', 'On • Tap to manage devices')
                  : _s('state_off', 'Off')),
          value: _bluetoothEnabled && !_airplaneMode,
          onChanged: _airplaneMode ? null : _toggleBluetooth,
          onTapTitle: () {
            _updateUi(() => _connectivitySubmenu = 'bluetooth');
            if (_bluetoothEnabled && !_airplaneMode) {
              _scanBluetooth();
            }
          },
          radius: const BorderRadius.all(Radius.circular(6)),
        ),
        const SizedBox(height: 2),
        buildToggleRow(
          icon: Icons.airplanemode_active_rounded,
          title: _s('airplane_mode', 'Airplane mode'),
          subtitle: _airplaneMode
              ? _s('airplane_on_sub', 'On • Wi-Fi & Bluetooth disabled')
              : _s('state_off', 'Off'),
          value: _airplaneMode,
          onChanged: _toggleAirplaneMode,
          radius: const BorderRadius.only(
            topLeft: Radius.circular(6),
            topRight: Radius.circular(6),
            bottomLeft: Radius.circular(20),
            bottomRight: Radius.circular(20),
          ),
        ),
      ],
    );
  }
}
