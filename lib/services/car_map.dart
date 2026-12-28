import 'package:flutter/services.dart';

import '../providers/app_state_provider.dart';
import 'external_commands/external_command_models.dart';
import 'wardrive_route.dart';

const _channel = MethodChannel('meshmapper/car');

void unbindCarMap() => _channel.setMethodCallHandler(null);

// Pull only while the projected screen is visible. Never send radio IDs,
// credentials or history selections to the car.
void bindCarMap(AppStateProvider Function() read) {
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'control') {
      return carControl(read(), call.arguments as Map);
    }
    if (call.method != 'snapshot') throw MissingPluginException();
    return carSnapshot(read());
  });
}

Map<String, Object>? carSnapshot(AppStateProvider state) {
  final start = state.wardriveStartedAt;
  final gps = state.currentPosition;
  if (!state.isConnected) return null;
  if (!state.hasGpsLock || gps == null) return {'waiting': true};

  return {
    'lat': gps.latitude,
    'lon': gps.longitude,
    'session': state.wardriveId ?? 'idle',
    'mode': state.carMode,
    'route': [
      for (final p in projectedRoute?.points ?? const <Fix>[]) [p.lat, p.lon]
    ],
    'repeaters': [
      for (final r in state.repeaters)
        if ((r.enabled == 1 || r.enabled == 2) && (r.lat != 0 || r.lon != 0))
          [r.lat, r.lon, r.name],
    ],
    'samples': [
      for (final p in state.rxPings)
        if (start != null && !p.timestamp.isBefore(start))
          [p.latitude, p.longitude, 0],
      for (final p in state.discLogEntries)
        if (start != null && !p.timestamp.isBefore(start))
          [p.latitude, p.longitude, p.discoveredNodes.isEmpty ? 1 : 2],
      for (final p in state.traceLogEntries)
        if (start != null && !p.timestamp.isBefore(start))
          [p.latitude, p.longitude, p.success ? 2 : 1],
      for (final p in state.txPings)
        if (start != null && !p.timestamp.isBefore(start))
          [p.latitude, p.longitude, p.heardRepeaters.isEmpty ? 1 : 2],
    ],
  };
}

Future<String> carControl(AppStateProvider state, Map args) async {
  final mode = args['mode'];
  final kind = switch (args['operation']) {
    'ping' => ExternalSessionCommandKind.manualPing,
    'start' => ExternalSessionCommandKind.startSession,
    'stop' => ExternalSessionCommandKind.stopSession,
    _ => null,
  };
  if (kind == null ||
      args['issued'] is! int ||
      (kind != ExternalSessionCommandKind.manualPing &&
          mode != 'hybrid' &&
          mode != 'passive')) {
    return 'Unknown action';
  }
  if (args['session'] != (state.wardriveId ?? 'idle') ||
      (kind == ExternalSessionCommandKind.stopSession &&
          state.carMode != mode)) {
    return 'Session changed';
  }
  final issued = DateTime.fromMillisecondsSinceEpoch(args['issued'] as int);
  final command = ExternalSessionCommand(
    id: 'aa-${issued.millisecondsSinceEpoch}',
    source: ExternalCommandSource.androidAuto,
    kind: kind,
    mode: kind == ExternalSessionCommandKind.manualPing ? null : mode as String,
    issuedAt: issued,
    expiresAt: issued.add(const Duration(seconds: 20)),
    sessionId: state.wardriveId,
  );
  final admission = state.admitExternalSessionCommand(command);
  if (!admission.shouldExecute) {
    return admission.reason?.compactText ?? 'Unavailable';
  }
  final result = await state.executeExternalSessionCommand(command, admission);
  if (!result.success) return result.message?.compactText ?? 'Unavailable';
  return switch (kind) {
    ExternalSessionCommandKind.manualPing => 'Ping sent',
    ExternalSessionCommandKind.startSession => 'Wardrive started',
    ExternalSessionCommandKind.stopSession => 'Stopping wardrive',
  };
}
