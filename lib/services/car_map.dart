import 'dart:convert';
import '../utils/build_flavor.dart';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../providers/app_state_provider.dart';
import 'external_commands/external_command_models.dart';
import 'wardrive_route.dart';
import 'map_coverage.dart';
import 'server_config.dart';
import 'live_speed_limits.dart';
import 'gps_service.dart';
import 'car_preferences.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/coverage_tile_palette.dart';
import '../utils/ping_colors.dart';
import '../utils/mvt_cells.dart';

const _channel = MethodChannel('meshmapper/car');

void unbindCarMap() => _channel.setMethodCallHandler(null);

// Pull only while the projected screen is visible. Never send radio IDs,
// credentials or history selections to the car.
bool canPlanFromCar(AppStateProvider state, DateTime now) =>
    activeGuide == null && stationaryCarFix(state, now);

bool stationaryCarFix(AppStateProvider state, DateTime now) {
  if (carMoving || !state.isConnected || !state.hasGpsLock) return false;
  final fix = state.carPosition;
  if (fix == null) return false;
  final age = now.difference(fix.timestamp);
  final speed = GpsService.speedOrNull(fix);
  // A measured 0.02 m/s with ±0.12 m/s accuracy is normal GPS drift.
  // The host still enforces parked-only taps and vetoes car motion.
  return !age.isNegative &&
      age.inSeconds < 5 &&
      speed != null &&
      speed >= 0 &&
      speed < 0.1 &&
      speed <= fix.speedAccuracy;
}

void bindCarMap(AppStateProvider Function() read,
    {bool Function()? openPlanner, bool Function()? plannerOpen}) {
  final grid = _CarCoverage();
  final limits = LiveSpeedLimits();
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'motion') {
      carMoving = call.arguments == true;
      return null;
    }
    if (call.method == 'planWardrive') {
      return canPlanFromCar(read(), DateTime.now()) &&
          openPlanner?.call() == true;
    }
    if (call.method == 'endGuidance') {
      projectedRoute = null;
      activeGuide = null;
      return null;
    }
    if (call.method == 'control') {
      return carControl(read(), call.arguments as Map);
    }
    if (call.method != 'snapshot') throw MissingPluginException();
    final state = read();
    final frame = carSnapshot(state);
    if (frame != null && frame.containsKey('lat')) {
      frame['canPlan'] =
          openPlanner != null && canPlanFromCar(state, DateTime.now());
      frame['plannerOpen'] = plannerOpen?.call() ?? false;
      final settings = await SharedPreferences.getInstance();
      final opacity = carOpacity(settings);
      frame['mapStyle'] =
          carMapStyle(carStylePreference(settings), state.preferences.mapStyle);
      frame['speedSide'] = settings.getString(speedSideKey) ?? 'auto';
      frame['speedUnit'] = settings.getString(speedUnitKey) ?? 'system';
      if (settings.getBool(liveSpeedKey) != true || state.offlineMode) {
        limits.clear();
      } else if (frame.containsKey('accuracy')) {
        final limit = limits.read(
            frame['lat'] as double,
            frame['lon'] as double,
            frame['accuracy'] as double,
            DateTime.now());
        if (limit != null) frame['limitKmh'] = limit;
      }
      if (personalClientBuild) {
        frame['grid'] = grid.snapshot(state, call.arguments as List, opacity);
      } else {
        frame['grid'] = const <List<num>>[];
        final scope = state.coverageOverlayContext;
        final prefs = state.preferences;
        if (scope != null &&
            state.vectorOverlayActive &&
            prefs.mapTilesEnabled) {
          frame['nativeCoverage'] = [
            coverageTemplate(scope.host.toLowerCase(), scope.gridSize,
                state.radioFilterQuery, scope.recentDays),
            jsonEncode(
                CoverageTilePalette.fillColorExpression(prefs.colorVisionType)),
            opacity,
          ];
        }
      }
    }
    return frame;
  });
}

Map<String, Object>? carSnapshot(AppStateProvider state) {
  final start = state.wardriveStartedAt;
  final gps = state.carPosition;
  if (!state.isConnected) return null;
  if (!state.hasGpsLock || gps == null) return {'waiting': true};

  final guide = activeGuide;
  final fix = (lat: gps.latitude, lon: gps.longitude);
  final now = DateTime.now();
  final guidance = guide?.update(fix, now);
  if (guide != null && guide.arrived) {
    activeGuide = null;
    projectedRoute = null;
  } else if (guide != null && !state.offlineMode) {
    guide.checkReroute(fix, now);
    final scan = guide.adaptive;
    if (scan != null &&
        !scan.busy &&
        guide.offSince == null &&
        !guide.requesting) {
      final speed = gps.speed.isFinite ? math.max(0.0, gps.speed) : 0.0;
      final host = state.coverageHostCode;
      final key = state.radioFilterKey;
      final origin = guide.progress;
      Iterable<Fix> observations() sync* {
        if (start == null) return;
        for (final p in state.txPings) {
          if (!p.timestamp.isBefore(start)) {
            yield (lat: p.latitude, lon: p.longitude);
          }
        }
        for (final p in state.rxPings) {
          if (!p.timestamp.isBefore(start)) {
            yield (lat: p.latitude, lon: p.longitude);
          }
        }
      }

      bool current() =>
          activeGuide == guide &&
          !state.offlineMode &&
          state.isConnected &&
          state.hasGpsLock &&
          state.coverageHostCode == host &&
          state.radioFilterKey == key &&
          guide.offSince == null &&
          !guide.requesting &&
          (guide.progress - origin).abs() < 80 &&
          guide.turnDistance > math.max(170, speed * 14);
      if (host != null && current()) {
        scan
            .scan(
                road: guide.route,
                progress: origin,
                elapsed: guide.elapsedSeconds,
                speed: speed,
                now: now,
                scope: (host, key),
                current: current,
                observations: observations(),
                fetch: (x, y) => state.routeTile(host, x, y))
            .then((next) {
          if (next == null || !current()) return;
          projectedRoute = next;
          activeGuide =
              DriveGuide(next, reroute: guide.reroute, adaptive: scan);
        });
      }
    }
  }
  final heading = state.mapHeading;
  final bearing = state.preferences.mapAlwaysNorth ? 0.0 : (heading ?? 0.0);
  return {
    'lat': gps.latitude,
    'lon': gps.longitude,
    'bearing': bearing,
    if (gps.speed.isFinite &&
        gps.speed >= 0 &&
        now.difference(gps.timestamp).inSeconds <= 10) ...{
      'kmh': (gps.speed * 3.6).round(),
      'accuracy': gps.accuracy,
    },
    'speed': gps.speed.isFinite ? math.max(0.0, gps.speed) : 0.0,
    'follow': !state.preferences.mapAlwaysNorth,
    if (guidance != null) 'guidance': guidance,
    // Keep the marker upright until GPS supplies a course.
    'arrow': heading == null ? 0.0 : (heading - bearing) % 360,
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
          [p.latitude, p.longitude, PingColors.rx.toARGB32()],
      for (final p in state.discLogEntries)
        if (start != null && !p.timestamp.isBefore(start))
          [
            p.latitude,
            p.longitude,
            (p.discoveredNodes.isEmpty
                    ? PingColors.discFail
                    : PingColors.discSuccess)
                .toARGB32()
          ],
      for (final p in state.traceLogEntries)
        if (start != null && !p.timestamp.isBefore(start))
          [
            p.latitude,
            p.longitude,
            (p.success ? PingColors.traceSuccess : PingColors.noResponse)
                .toARGB32()
          ],
      for (final p in state.txPings)
        if (start != null && !p.timestamp.isBefore(start))
          [
            p.latitude,
            p.longitude, // The phone treats multi-hop-only echoes as RX.
            (p.heardRepeaters.isEmpty
                    ? PingColors.txFail
                    : p.heardRepeaters.any((echo) => echo.pathHops == null)
                        ? PingColors.txSuccess
                        : PingColors.rx)
                .toARGB32()
          ],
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

// Return immediately even on a slow link. Completed tiles are picked up
// by the next location poll without delaying controls or GPS updates.
class _CarCoverage {
  Object? _view;
  Object? _layer;
  DateTime _expires = DateTime(0);
  List<List<num>> _rows = [];

  List<List<num>> snapshot(
      AppStateProvider state, List viewport, double opacity) {
    final scope = state.coverageOverlayContext;
    final gps = state.carPosition;
    final prefs = state.preferences;
    if (scope == null ||
        gps == null ||
        !state.vectorOverlayActive ||
        !prefs.mapTilesEnabled) {
      _view = null;
      _layer = null;
      return _rows = [];
    }
    final zoom = (viewport[0] as num).toDouble();
    final width = (viewport[1] as int).toDouble();
    final height = (viewport[2] as int).toDouble();
    // A diagonal-sized square covers all headings without fetching on turns.
    // A tilted camera shows more ground beyond the centre than behind it.
    final side = math.sqrt(width * width + height * height) * 1.65;
    final tiles = coverageTiles(
        gps.latitude,
        gps.longitude,
        zoom,
        prefs.mapAlwaysNorth ? width : side,
        prefs.mapAlwaysNorth ? height : side);
    // Rows are georeferenced. Reproject them until the replacement
    // viewport is complete, but never mix regions, filters or palettes.
    final layer =
        (ServerConfig.revision.value, scope, prefs.colorVisionType, opacity);
    final view = (layer, Object.hashAll(tiles), state.coveragePatchVersion);
    if (view == _view && DateTime.now().isBefore(_expires)) return _rows;
    if (_layer != layer) _rows = [];
    _layer = layer;
    _view = view;
    _expires = DateTime.now().add(const Duration(minutes: 5));
    state.mapCoverage.load(scope, tiles).then((cells) {
      if (_view != view || state.coverageOverlayContext != scope) return;
      final merged = {for (final c in cells) c.id: c};
      for (final patch in state.coveragePatchCells.values) {
        final b = patch.bounds(scope.gridSize);
        if (coverageTiles(b[0], b[1], tiles.first.z.toDouble(), 0, 0)
            .any(tiles.contains)) {
          merged[patch.id] = patch;
        }
      }
      final alpha = (opacity * 255).round();
      final colors = [
        for (var i = 1; i <= 6; i++)
          int.parse(
                  CoverageTilePalette.colorsForStatus(prefs.colorVisionType, i)
                      .first
                      .substring(1),
                  radix: 16) |
              (alpha << 24)
      ];
      _rows = [for (final c in merged.values) _row(c, scope.gridSize, colors)];
    }).catchError((Object error) {
      if (_view == view) {
        _expires = DateTime.now().add(const Duration(seconds: 45));
      }
    });
    return _rows;
  }

  List<num> _row(CoverageCell cell, int size, List<int> colors) =>
      [...cell.bounds(size), colors[cell.st.clamp(1, 6) - 1]];
}
