import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/app_state_provider.dart';
import '../../services/car_map.dart';
import '../../services/car_preferences.dart';
import '../../services/live_speed_limits.dart';
import '../../services/wardrive_route.dart';
import '../route_planner.dart';
import 'settings_section_card.dart';

class AndroidAutoSettingsPage extends StatelessWidget {
  const AndroidAutoSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
      appBar: AppBar(title: const Text('Android Auto')),
      body: ValueListenableBuilder<bool>(
          valueListenable: carConnected,
          builder: (_, connected, child) => connected
              ? child!
              : const Center(child: Text('Android Auto disconnected')),
          child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              children: const [
                _PlannerTile(),
                _MapSettings(),
                _CarSpeedSettings()
              ])));
}

class _PlannerTile extends StatefulWidget {
  const _PlannerTile();
  @override
  State<_PlannerTile> createState() => _PlannerTileState();
}

class _PlannerTileState extends State<_PlannerTile> {
  late final Timer _timer;
  @override
  void initState() {
    super.initState();
    // GPS freshness changes even when the provider has no new fix.
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppStateProvider>();
    final allowed = canPlanFromCar(state, DateTime.now());
    final navigating = activeGuide != null;
    return SettingsSectionCard(children: [
      ListTile(
          leading: const Icon(Icons.route_outlined),
          title: Text(navigating ? 'End guidance' : 'Plan a wardrive'),
          subtitle: Text(navigating
              ? 'Clear the active route'
              : allowed
                  ? 'Fastest, Coverage or Explore'
                  : !state.isConnected
                      ? 'Connect your radio while parked'
                      : 'Park and wait for a stationary GPS fix'),
          enabled: navigating || allowed,
          onTap: () {
            if (!carConnected.value) return;
            if (activeGuide != null) {
              setState(() {
                activeGuide = null;
                projectedRoute = null;
              });
            } else if (canPlanFromCar(state, DateTime.now())) {
              RoutePlanner.showOnPhone(Navigator.of(context), state: state);
            }
          })
    ]);
  }
}

class _MapSettings extends StatefulWidget {
  const _MapSettings();
  @override
  State<_MapSettings> createState() => _MapSettingsState();
}

class _MapSettingsState extends State<_MapSettings> {
  final settings = SharedPreferences.getInstance();
  double? _drag;
  @override
  Widget build(BuildContext context) => FutureBuilder<SharedPreferences>(
      future: settings,
      builder: (context, snapshot) {
        final prefs = snapshot.data;
        if (prefs == null) return const SizedBox.shrink();
        final opacity = _drag ?? carOpacity(prefs);
        final style = carStylePreference(prefs);
        return SettingsSectionCard(title: 'Car map', children: [
          ListTile(
            title: const Text('Map style'),
            subtitle: Text(switch (style) {
              'auto' => 'Follow Android Auto day and night mode',
              'phone' => 'Follow the map button on the phone',
              'satellite' => 'Esri imagery with street names and roads',
              _ => 'Use this driving style at all times',
            }),
            trailing: DropdownButton<String>(
              value: style,
              items: [
                for (final entry in carStyles.entries)
                  DropdownMenuItem(value: entry.key, child: Text(entry.value))
              ],
              onChanged: (value) async {
                if (value == null) return;
                await prefs.setString(carStyleKey, value);
                if (mounted) setState(() {});
              },
            ),
          ),
          ListTile(
            title: const Text('Coverage opacity'),
            subtitle: Slider(
                value: opacity,
                divisions: 20,
                onChanged: (v) => setState(() => _drag = v),
                onChangeEnd: (v) {
                  prefs.setDouble(carOpacityKey, v);
                  setState(() => _drag = null);
                }),
            trailing: Text('${(opacity * 100).round()}%'),
          ),
        ]);
      });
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
        return SettingsSectionCard(title: 'Speed display', children: [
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
