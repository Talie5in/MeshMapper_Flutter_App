import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Android Auto projection is independent of the BLE radio connection.
final carConnected = ValueNotifier(false);
bool carMoving = false;

const carStyleKey = 'aa.mapStyle';
const carOpacityKey = 'aa.coverageOpacity';
const carStyles = {
  'auto': 'Automatic',
  'phone': 'Match phone',
  'day': 'Driving – Day',
  'night': 'Driving – Night',
  'satellite': 'Satellite',
};

String carStylePreference(SharedPreferences prefs) {
  final style = prefs.getString(carStyleKey);
  return carStyles.containsKey(style) ? style! : 'auto';
}

String carMapStyle(String choice, String phone) {
  if (choice != 'phone') return choice;
  return switch (phone) {
    'dark' => 'dark',
    'light' => 'bright',
    'satellite' => 'satellite',
    _ => 'liberty',
  };
}

double carOpacity(SharedPreferences prefs) =>
    (prefs.getDouble(carOpacityKey) ?? .30).clamp(0.0, 1.0);
