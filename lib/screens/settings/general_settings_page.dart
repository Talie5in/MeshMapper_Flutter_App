import 'package:flutter/foundation.dart'
    show kIsWeb, defaultTargetPlatform, TargetPlatform;
import 'package:flutter/material.dart';
import 'package:geolocator/geolocator.dart';
import 'package:provider/provider.dart';

import '../../providers/app_state_provider.dart';
import '../../widgets/background_location_setup.dart';
import 'settings_section_card.dart';
import '../../utils/build_flavor.dart';
import '../../services/live_speed_limits.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Settings folder: General.
class GeneralSettingsPage extends StatelessWidget {
  const GeneralSettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppStateProvider>();
    final prefs = appState.preferences;

    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 40,
        title: const Text('General', style: TextStyle(fontSize: 18)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
        children: [
          SettingsSectionCard(title: 'Appearance', children: [
            SwitchListTile(
              secondary: Icon(
                prefs.themeMode == 'dark' ? Icons.dark_mode : Icons.light_mode,
              ),
              title: const Text('Theme'),
              subtitle:
                  Text(prefs.themeMode == 'dark' ? 'Dark mode' : 'Light mode'),
              value: prefs.themeMode == 'dark',
              onChanged: (isDark) {
                appState.setThemeMode(isDark ? 'dark' : 'light');
              },
            ),
            SwitchListTile(
              secondary: Icon(
                prefs.isImperial ? Icons.square_foot : Icons.straighten,
              ),
              title: const Text('Units'),
              subtitle: Text(
                  prefs.isImperial ? 'Imperial (mi, ft)' : 'Metric (km, m)'),
              value: prefs.isImperial,
              onChanged: (isImperial) {
                appState.setUnitSystem(isImperial ? 'imperial' : 'metric');
              },
            ),
          ]),

          if (aaClientBuild &&
              !kIsWeb &&
              defaultTargetPlatform == TargetPlatform.android)
            const _CarSpeedSettings(),
          SettingsSectionCard(title: 'Sounds', children: [
            SwitchListTile(
              secondary: Icon(
                  appState.isSoundEnabled ? Icons.volume_up : Icons.volume_off),
              title: const Text('Sound Notifications'),
              subtitle: Text(
                  appState.isSoundEnabled ? 'Plays on ping events' : 'Silent'),
              value: appState.isSoundEnabled,
              onChanged: (_) => appState.toggleSoundEnabled(),
            ),
            if (appState.isSoundEnabled) ...[
              SwitchListTile(
                secondary: const SizedBox(width: 24),
                title: const Text('Ping Sent'),
                subtitle: const Text('Sound when TX ping or discovery is sent'),
                value: appState.isTxSoundEnabled,
                onChanged: (value) => appState.setTxSoundEnabled(value),
              ),
              SwitchListTile(
                secondary: const SizedBox(width: 24),
                title: const Text('Response Received'),
                subtitle:
                    const Text('Sound when repeater echo or RX is received'),
                value: appState.isRxSoundEnabled,
                onChanged: (value) => appState.setRxSoundEnabled(value),
              ),
              SwitchListTile(
                secondary: const SizedBox(width: 24),
                title: const Text('Disconnect Alert'),
                subtitle: const Text(
                  'Triple beep when an automatic mode stops unexpectedly, '
                  'such as when your radio disconnects',
                ),
                value: appState.isDisconnectAlertEnabled,
                onChanged: (value) => appState.setDisconnectAlertEnabled(value),
              ),
            ],
          ]),

          // Only iOS has a background location permission to manage. Android
          // keeps GPS running through the session service, which needs none,
          // and the web build cannot hold the permission.
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
            SettingsSectionCard(title: 'Location', children: [
              _BackgroundModeToggle(appState: appState),
            ]),

          // Live Activities are iOS-only, so the switch would be inert
          // anywhere else.
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS)
            SettingsSectionCard(title: 'Live Activity', children: [
              SwitchListTile(
                secondary: const Icon(Icons.badge),
                title: const Text('Repeater Names on Live Activity'),
                subtitle: Text(prefs.liveActivityShowNames
                    ? 'Named rows on CarPlay and watch'
                    : 'Compact grid fits more repeaters'),
                value: prefs.liveActivityShowNames,
                onChanged: (value) {
                  appState.updatePreferences(
                      prefs.copyWith(liveActivityShowNames: value));
                },
              ),
            ]),

          // Exit Options (Android only). The Close App button itself sits on
          // the Settings tab.
          if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            SettingsSectionCard(title: 'Exit', children: [
              SwitchListTile(
                secondary: const Icon(Icons.exit_to_app),
                title: const Text('Close App After Disconnect'),
                subtitle:
                    const Text('Automatically exit the app when disconnecting'),
                value: prefs.closeAppAfterDisconnect,
                onChanged: (value) =>
                    appState.setCloseAppAfterDisconnect(value),
              ),
            ]),
        ],
      ),
    );
  }
}

/// Widget for Background Mode toggle (iOS "Always" location permission)
class _BackgroundModeToggle extends StatefulWidget {
  final AppStateProvider appState;

  const _BackgroundModeToggle({required this.appState});

  @override
  State<_BackgroundModeToggle> createState() => _BackgroundModeToggleState();
}

class _BackgroundModeToggleState extends State<_BackgroundModeToggle>
    with WidgetsBindingObserver {
  bool _hasAlwaysPermission = false;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkPermission();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Re-check permission when app comes back to foreground
    // (user may have changed it in Settings)
    if (state == AppLifecycleState.resumed) {
      _checkPermission();
    }
  }

  Future<void> _checkPermission() async {
    final hasPermission = await widget.appState.hasAlwaysLocationPermission();
    if (mounted) {
      setState(() {
        _hasAlwaysPermission = hasPermission;
        _isLoading = false;
      });
    }
  }

  Future<void> _requestPermission() async {
    setState(() => _isLoading = true);
    await setUpBackgroundLocation(context, widget.appState);
    await _checkPermission();
  }

  void _showDisableDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Disable Background Location'),
        content: const Text(
          'Background location can only be disabled through your device\'s Settings app.\n\n'
          'Go to Settings > Location and change permission to "While Using" or "Never".',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Geolocator.openAppSettings();
            },
            child: const Text('Open Settings'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      secondary: Icon(
        Icons.location_on,
        color: _hasAlwaysPermission ? Colors.green : null,
      ),
      title: const Text('Background Location'),
      subtitle: Text(
        _hasAlwaysPermission
            ? 'Location tracking works in background'
            : 'Enable for background wardriving',
      ),
      value: _hasAlwaysPermission,
      onChanged: _isLoading
          ? null
          : (value) {
              if (value) {
                _requestPermission();
              } else {
                // Can't revoke - direct to settings
                _showDisableDialog();
              }
            },
    );
  }
}

class _CarSpeedSettings extends StatefulWidget {
  const _CarSpeedSettings();
  @override
  State<_CarSpeedSettings> createState() => _CarSpeedSettingsState();
}

class _CarSpeedSettingsState extends State<_CarSpeedSettings> {
  final settings = SharedPreferences.getInstance();
  @override
  Widget build(BuildContext context) => FutureBuilder<SharedPreferences>(
      future: settings,
      builder: (context, snapshot) {
        final prefs = snapshot.data;
        if (prefs == null) return const SizedBox.shrink();
        return SettingsSectionCard(title: 'Android Auto', children: [
          ListTile(
              title: const Text('Speed display side'),
              subtitle: const Text(
                  'Auto places speed and limit opposite a wide side panel. Choose your side if needed.'),
              trailing: DropdownButton<String>(
                  value: prefs.getString(speedSideKey) ?? 'auto',
                  items: const [
                    DropdownMenuItem(value: 'auto', child: Text('Auto')),
                    DropdownMenuItem(value: 'left', child: Text('Left')),
                    DropdownMenuItem(value: 'right', child: Text('Right')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    await prefs.setString(speedSideKey, v);
                    if (mounted) setState(() {});
                  })),
          ListTile(
              title: const Text('Speed units'),
              subtitle: const Text(
                  'System uses the car when available, then the phone region.'),
              trailing: DropdownButton<String>(
                  value: prefs.getString(speedUnitKey) ?? 'system',
                  items: const [
                    DropdownMenuItem(value: 'system', child: Text('System')),
                    DropdownMenuItem(value: 'metric', child: Text('km/h')),
                    DropdownMenuItem(value: 'imperial', child: Text('mph')),
                  ],
                  onChanged: (v) async {
                    if (v == null) return;
                    await prefs.setString(speedUnitKey, v);
                    if (mounted) setState(() {});
                  })),
          SwitchListTile(
              title: const Text('Live speed limits'),
              subtitle: const Text(
                  'Send the approximate map area to the OpenStreetMap Overpass service while the car map is open. Silent visual warning only. Disabled during offline recording. Follow posted signs.'),
              value: prefs.getBool(liveSpeedKey) ?? false,
              onChanged: (v) async {
                await prefs.setBool(liveSpeedKey, v);
                if (mounted) setState(() {});
              }),
        ]);
      });
}
