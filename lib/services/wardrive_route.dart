import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import '../utils/coverage_summary.dart';
import '../utils/mvt_cells.dart';
import 'recent_coverage_service.dart';

part 'adaptive_coverage.dart';

typedef Fix = ({double lat, double lon});
typedef Cell = (int, int);

String coordinates(Fix p) => '${p.lat},${p.lon}';
double separation(Fix a, Fix b) =>
    Geolocator.distanceBetween(a.lat, a.lon, b.lat, b.lon);

class RoadRoute {
  final double metres;
  final double seconds;
  final List<Fix> points;
  final List<RoadStep> steps;
  RoadRoute(this.metres, this.seconds, this.points, [this.steps = const []]);

  late final offsets = <double>[0, ..._offsets()];
  Iterable<double> _offsets() sync* {
    double sum = 0;
    for (int i = 1; i < points.length; i++) {
      sum += separation(points[i - 1], points[i]);
      yield sum;
    }
  }

  // Sample road segments, including long stretches without junctions.
  late final samples = <Fix>[points.first, ..._sample()];
  Iterable<Fix> _sample() sync* {
    for (var i = 1; i < points.length; i++) {
      final a = points[i - 1], b = points[i];
      final count = math.max(1, (separation(a, b) / 90).ceil());
      for (var n = 1; n <= count; n++) {
        yield (
          lat: a.lat + (b.lat - a.lat) * n / count,
          lon: a.lon + (b.lon - a.lon) * n / count
        );
      }
    }
  }

  late final cells = samples.map((p) {
    final steps = kCoverageGridSteps[300]!;
    final c = GridCell.containing(p.lat, p.lon, steps.first, steps.last);
    return (c.i, c.j);
  }).toSet();

  bool near(RoadRoute direct) {
    if (metres > direct.metres + math.min(5000, direct.metres * .10) ||
        seconds > direct.seconds + 600 ||
        direct.metres > 100000) {
      return false;
    }
    return samples.every((p) => direct.samples
        .any((q) => (p.lat - q.lat).abs() < .014 && separation(p, q) <= 1500));
  }

  Uri mapsUrl({required bool via, required bool fromGps}) {
    final stops = <String>[];
    if (via && samples.length > 3) {
      for (final fraction in [.25, .5, .75]) {
        stops.add(
            coordinates(samples[((samples.length - 1) * fraction).round()]));
      }
    }
    return Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'travelmode': 'driving',
      if (!fromGps) 'origin': coordinates(points.first),
      'destination': coordinates(points.last),
      if (stops.isNotEmpty) 'waypoints': stops.join('|'),
    });
  }
}

class RoutePlan {
  final RoadRoute direct;
  final RoadRoute chosen;
  final String reason;
  RoutePlan(this.direct, this.chosen, this.reason);
}

// Missing or aggregated tiles cannot establish that a cell is unchecked.
Future<RoutePlan> chooseRoute(
    List<RoadRoute> routes, Future<Uint8List?> Function(int, int)? fetch,
    {bool loop = false}) async {
  final direct = routes.first;
  RoutePlan fallback(String reason) => RoutePlan(direct, direct,
      loop ? 'Using a loop within budget without coverage ranking.' : reason);
  if (fetch == null) {
    return fallback('No regional coverage available. Using direct route.');
  }
  final candidates =
      loop ? routes : [direct, ...routes.skip(1).where((r) => r.near(direct))];
  if (candidates.length == 1) {
    return fallback('No nearby alternative within the limits.');
  }
  final tiles = {
    for (final r in candidates)
      for (final p in r.samples) recentCoverageTile(p.lat, p.lon)
  };
  if (tiles.length > 24) {
    return fallback('Route too large for a local coverage check.');
  }
  final checked = <Cell>{};
  try {
    for (final t in tiles) {
      final bytes = await fetch(t.x, t.y);
      if (bytes == null) {
        return fallback('Coverage incomplete. Using direct route.');
      }
      if (bytes.isEmpty) continue;
      for (final c in decodeCoverageCells(bytes)) {
        if (c.isBlock) {
          return fallback('Coverage too coarse. Using direct route.');
        }
        checked.add((c.i, c.j));
      }
    }
  } catch (_) {
    return fallback('Coverage unavailable. Using direct route.');
  }
  int score(RoadRoute r) => r.cells.difference(checked).length;
  var best = direct;
  for (final r in candidates.skip(1)) {
    if (score(r) > score(best)) best = r;
  }
  return RoutePlan(
      direct,
      best,
      loop
          ? '${score(best)} potentially unchecked cells on this loop.'
          : best == direct
              ? 'Direct route is best for unchecked cells.'
              : '${score(best) - score(direct)} more unchecked cells than direct (estimated).');
}

class RoadStep {
  final double at, elapsed;
  final String cue;
  // StandardMessageCodec values, independent of the human-readable cue.
  final Map<String, Object> maneuver;
  const RoadStep(this.at, this.elapsed, this.cue, this.maneuver);
}

// OSRM can report a default driving_side even on the opposite carriageway.
// Read the initial bend of the circulating road, excluding the outgoing road
// that OSRM appends to a compact "roundabout turn" instruction.
bool? _clockwiseArc(Map step) {
  final coords = step['geometry']?['coordinates'];
  if (coords is! List || coords.length < 3) return null;
  double? previous;
  double bend = 0;
  for (var i = 1; i < math.min(coords.length, 5); i++) {
    final a = coords[i - 1], b = coords[i];
    final east = (b[0] - a[0]) * math.cos(a[1] * math.pi / 180);
    final north = b[1] - a[1];
    if (east == 0 && north == 0) continue;
    final heading = math.atan2(east, north);
    if (previous != null) {
      final delta = heading - previous;
      bend += math.atan2(math.sin(delta), math.cos(delta));
      if (bend.abs() >= math.pi / 24) return bend > 0;
    }
    previous = heading;
  }
  return null;
}

Map<String, Object> _maneuver(Map step, bool? clockwise) {
  final m = step['maneuver'] as Map;
  final road = (step['name'] as String?)?.trim() ?? '';
  final exit = m['exit'];
  return {
    'type': m['type'] as String? ?? 'unknown',
    if (m['modifier'] is String) 'modifier': m['modifier'] as String,
    if (road.isNotEmpty) 'road': road,
    if (exit is int && exit > 0) 'exit': exit,
    if (clockwise != null) 'clockwise': clockwise,
    if (step['driving_side'] != null)
      'drivingSide': step['driving_side'] as String,
  };
}

String _instruction(Map step) {
  final m = step['maneuver'] as Map;
  final type = m['type'];
  final direction =
      (m['modifier'] as String?)?.replaceAll('uturn', 'U-turn') ?? '';
  final road = (step['name'] as String?)?.trim() ?? '';
  final action = switch (type) {
    'arrive' => 'Arrive at destination',
    'depart' => 'Continue',
    'roundabout' ||
    'rotary' ||
    'roundabout turn' =>
      m['exit'] == null ? 'Enter roundabout' : 'Roundabout · exit ${m["exit"]}',
    'exit roundabout' || 'exit rotary' => 'Exit roundabout',
    'merge' => 'Merge $direction',
    'fork' => 'Keep $direction',
    'off ramp' => 'Take exit $direction',
    'on ramp' => 'Take ramp $direction',
    _ when direction == 'U-turn' => 'Make a U-turn',
    _ when direction == 'straight' || direction.isEmpty => 'Continue',
    _ => 'Turn $direction',
  };
  return road.isEmpty || type == 'arrive'
      ? action.trim()
      : '${action.trim()} · $road';
}

RoadRoute parseRoadRoute(Map r) {
  final points = <Fix>[
    for (final pair in r['geometry']['coordinates'])
      (lat: (pair[1] as num).toDouble(), lon: (pair[0] as num).toDouble())
  ];
  if (points.length < 2 ||
      r['distance'] <= 0 ||
      points.any((p) => p.lat.abs() > 90 || p.lon.abs() > 180)) {
    throw const FormatException('No usable road geometry.');
  }
  double distance = 0, elapsed = 0;
  final steps = <RoadStep>[];
  Map<String, Object> arrival = const {'type': 'arrive'};
  for (final leg in r['legs']) {
    bool? circle;
    final raw = leg['steps'] as List;
    for (var i = 0; i < raw.length; i++) {
      final step = raw[i] as Map;
      final type = step['maneuver']['type'];
      final entering =
          type == 'roundabout' || type == 'rotary' || type == 'roundabout turn';
      final exiting = type == 'exit roundabout' || type == 'exit rotary';
      // Routes may begin partway around a roundabout.
      if (entering ||
          (type == 'depart' &&
              i + 1 < raw.length &&
              const {'exit roundabout', 'exit rotary'}
                  .contains(raw[i + 1]['maneuver']['type']))) {
        circle = _clockwiseArc(step) ??
            switch (step['driving_side']) {
              'left' => true,
              'right' => false,
              _ => null,
            };
      } else if (!exiting) {
        circle = null;
      }
      if (type == 'arrive') {
        arrival = _maneuver(step, null);
      } else if (type != 'depart') {
        steps.add(RoadStep(
            distance, elapsed, _instruction(step), _maneuver(step, circle)));
      }
      distance += step['distance'] as num;
      elapsed += step['duration'] as num;
    }
  }
  final metres = (r['distance'] as num).toDouble();
  final seconds = (r['duration'] as num).toDouble();
  steps.add(RoadStep(metres, seconds, 'Arrive at destination', arrival));
  return RoadRoute(metres, seconds, points, steps);
}

DateTime _lastRequest = DateTime(0);
Future<List<RoadRoute>> roadRoutes(Fix a, Fix b,
    {List<Fix> via = const [], bool shaping = false}) async {
  final points = [a, ...via, b];
  final path = points.map((p) => '${p.lon},${p.lat}').join(';');
  final uri = Uri.https('router.project-osrm.org', '/route/v1/driving/$path', {
    'alternatives': via.isEmpty ? '3' : 'false',
    'overview': 'full',
    'geometries': 'geojson',
    'steps': 'true',
    if (shaping) 'waypoints': '0;${points.length - 1}',
    'radiuses': shaping
        ? '50;30;140;30;50'
        : List.filled(points.length, via.isEmpty ? '100' : '300').join(';')
  });
  // Honour the demo service's request limit, including automatic reroutes.
  while (DateTime.now().difference(_lastRequest).inMilliseconds < 1100) {
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  _lastRequest = DateTime.now();
  final response = await http.get(uri, headers: {
    'User-Agent': 'MeshMapper-AA/1.0 (local wardrive navigation)'
  }).timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) {
    throw const FormatException('No driving route.');
  }
  final routes = jsonDecode(response.body)['routes'] as List;
  if (routes.isEmpty) throw const FormatException('No driving route.');
  return [for (final r in routes) parseRoadRoute(r)];
}

bool fitsLoop(RoadRoute r, Fix start, double limit) =>
    r.metres <= limit &&
    r.metres >= limit * .25 &&
    separation(r.points.first, start) < 100 &&
    separation(r.points.last, start) < 100 &&
    r.points.every((p) => separation(start, p) <= limit / 2);

Future<List<RoadRoute>> exploreRoutes(Fix start, double limit) async {
  final routes = <RoadRoute>[];
  for (final angle in [0.0, math.pi, math.pi / 2]) {
    Fix anchor(double a) => (
          lat: start.lat + math.cos(a) * limit / 650000,
          lon: start.lon +
              math.sin(a) *
                  limit /
                  (650000 * math.cos(start.lat * math.pi / 180))
        );
    try {
      final r = (await roadRoutes(start, start,
              via: [anchor(angle), anchor(angle + 1.8)]))
          .first;
      if (fitsLoop(r, start, limit)) routes.add(r);
    } on FormatException {
      continue;
    }
  }
  if (routes.isEmpty) {
    throw const FormatException(
        'No nearby loop fits this distance. Try a different budget.');
  }
  routes.sort((a, b) => b.metres.compareTo(a.metres));
  return routes;
}

RoadRoute? projectedRoute;
DriveGuide? activeGuide;

class DriveGuide {
  DriveGuide(this.route,
      {this.reroute = false, this.fetch = roadRoutes, this.adaptive});
  final Future<List<RoadRoute>> Function(Fix, Fix) fetch;
  final RoadRoute route;
  final bool reroute;
  final AdaptiveCoverage? adaptive;
  double elapsedSeconds = 0;
  double turnDistance = 0;
  int segment = 0;
  double progress = 0;
  DateTime? offSince, lastAttempt;
  bool arrived = false, requesting = false;
  String? error;

  // Project onto road segments, not just junctions. Limit forward jumps at
  // crossings so the end of a loop cannot match its starting position.
  Map<String, Object> update(Fix fix, DateTime now) {
    final d = route.offsets;
    final pts = route.points;
    double nearest = double.infinity, along = 0;
    int best = segment;
    final cos = math.cos(fix.lat * math.pi / 180);
    for (int i = math.max(0, segment - 5);
        i < pts.length - 1 && d[i] <= d[segment + 1] + 800;
        i++) {
      final a = pts[i], b = pts[i + 1];
      final x = (b.lon - a.lon) * cos, y = b.lat - a.lat;
      final t = (((fix.lon - a.lon) * cos * x + (fix.lat - a.lat) * y) /
              math.max(1e-20, x * x + y * y))
          .clamp(0.0, 1.0);
      final candidate = d[i] + (d[i + 1] - d[i]) * t;
      if (candidate + 40 < progress * d.last / route.metres) continue;
      final delta = separation(
          fix, (lat: a.lat + t * y, lon: a.lon + t * (b.lon - a.lon)));
      if (delta < nearest - 1) {
        nearest = delta;
        best = i;
        along = candidate;
      }
    }
    if (nearest > 65) {
      offSince ??= now;
      return {
        'cue': requesting ? 'Recalculating…' : error ?? 'Off route',
        'off': true
      };
    }
    offSince = null;
    error = null;
    segment = best;
    progress = along * route.metres / math.max(1, d.last);
    final remaining = math.max(0.0, route.metres - progress);
    arrived = remaining < 30 && separation(fix, pts.last) < 35;
    double at = 0, elapsed = 0;
    for (final step in route.steps) {
      if (step.at > progress + 3 || step == route.steps.last) {
        final fraction =
            ((progress - at) / math.max(1, step.at - at)).clamp(0.0, 1.0);
        final seconds =
            route.seconds - elapsed - fraction * (step.elapsed - elapsed);
        elapsedSeconds = route.seconds - seconds;
        turnDistance = step.at - progress;
        return {
          'cue': arrived ? 'Arrived' : step.cue,
          'maneuver': step.maneuver,
          'distance': math.max(0.0, step.at - progress),
          'remaining': remaining,
          'stepSeconds':
              math.max(0, ((1 - fraction) * (step.elapsed - elapsed)).round()),
          'seconds': math.max(0, seconds.round())
        };
      }
      at = step.at;
      elapsed = step.elapsed;
    }
    return {'cue': 'Route preview', 'off': true};
  }

  Future<void> checkReroute(Fix fix, DateTime now) async {
    final query = adaptive?.lastQuery;
    if (!reroute ||
        (query != null && now.difference(query).inSeconds < 60) ||
        requesting ||
        offSince == null ||
        now.difference(offSince!).inSeconds < 10 ||
        (lastAttempt != null && now.difference(lastAttempt!).inSeconds < 60)) {
      return;
    }
    requesting = true;
    lastAttempt = now;
    try {
      final next = (await fetch(fix, route.points.last)).first;
      if (activeGuide != this || offSince == null) return;
      if (next.seconds > route.seconds + 600 ||
          next.metres >
              route.metres - progress + math.min(5000, route.metres * .10)) {
        error = 'Detour too long · review when parked';
        return;
      }
      projectedRoute = next;
      activeGuide = DriveGuide(next, reroute: true)..lastAttempt = now;
    } catch (_) {
      error = 'Off route · routing unavailable';
    } finally {
      requesting = false;
    }
  }
}
