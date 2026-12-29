import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mesh_mapper/models/user_preferences.dart';
import 'package:mesh_mapper/providers/app_state_provider.dart';
import 'package:mesh_mapper/screens/settings_screen.dart';
import 'package:mesh_mapper/services/car_preferences.dart';
import 'package:mesh_mapper/utils/build_flavor.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Phone extends ChangeNotifier implements AppStateProvider {
  @override
  final preferences = const UserPreferences();
  @override
  bool get autoPingEnabled => false;
  @override
  bool get isPortalLoggedIn => false;
  @override
  bool get shouldShowWatchDiagnostics => false;
  @override
  bool get developerModeEnabled => false;
  @override
  bool isConnected = true;
  @override
  bool get hasGpsLock => true;
  double speed = 0;
  @override
  Position get carPosition => Position(
      latitude: 0,
      longitude: 0,
      timestamp: DateTime.now().subtract(const Duration(milliseconds: 100)),
      accuracy: 5,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: speed,
      speedAccuracy: 1);
  @override
  dynamic noSuchMethod(Invocation i) =>
      i.memberName == #grants ? null : super.noSuchMethod(i);
}

void main() {
  test('independent map defaults and phone styles', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    expect(carOpacity(prefs), .30);
    expect(carStylePreference(prefs), 'auto');
    expect(carMapStyle('phone', 'light'), 'day');
    expect(carMapStyle('phone', 'dark'), 'night');
    for (final name in ['liberty', 'satellite']) {
      expect(carMapStyle('phone', name), name);
      expect(carMapStyle('night', name), 'night');
    }
    await prefs.setDouble(carOpacityKey, .65);
    expect(carOpacity(prefs), .65);
  });

  testWidgets('AA folder follows projection, planner needs a stopped fix',
      (t) async {
    SharedPreferences.setMockInitialValues({});
    final state = _Phone();
    addTearDown(() {
      carConnected.value = false;
      carMoving = false;
    });
    await t.pumpWidget(ChangeNotifierProvider<AppStateProvider>.value(
        value: state, child: const MaterialApp(home: SettingsScreen())));
    final folder = find.text('Android Auto');
    expect(folder, findsNothing);
    expect(find.text('Plan a wardrive'), findsNothing);
    carConnected.value = true;
    await t.pumpAndSettle();
    if (!aaClientBuild) {
      expect(folder, findsNothing);
      return;
    }
    await t.tap(folder);
    await t.pumpAndSettle();
    expect(find.text('Automatic'), findsOneWidget);
    expect(find.text('30%'), findsOneWidget);
    await t.tap(find.text('Automatic'));
    await t.pumpAndSettle();
    await t.tap(find.text('Match phone').last);
    await t.pumpAndSettle();
    expect(carStylePreference(await SharedPreferences.getInstance()), 'phone');
    final planner = find.text('Plan a wardrive');
    state.speed = 12;
    await t.pump(const Duration(seconds: 1));
    expect(find.text('Park and wait for a stationary GPS fix'), findsOneWidget);
    state.speed = 0;
    await t.pump(const Duration(seconds: 1));
    await t.tap(planner);
    await t.pumpAndSettle();
    expect(find.text('Destination'), findsOneWidget);
    carMoving = true;
    await t.pump(const Duration(seconds: 1));
    await t.pumpAndSettle();
    expect(find.text('Destination'), findsNothing);
    carMoving = false;
    await t.pump(const Duration(seconds: 1));
    await t.tap(planner);
    await t.pumpAndSettle();
    expect(find.text('Destination'), findsOneWidget);
    carConnected.value = false;
    await t.pumpAndSettle();
    expect(find.text('Android Auto disconnected'), findsOneWidget);
    expect(find.text('Destination'), findsNothing);
    await t.pageBack();
    await t.pumpAndSettle();
    expect(folder, findsNothing);
  });
}
