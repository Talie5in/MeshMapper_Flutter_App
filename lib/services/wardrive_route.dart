import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;

import '../utils/coverage_summary.dart';
import '../utils/mvt_cells.dart';
import 'recent_coverage_service.dart';

typedef Fix = ({double lat, double lon});
typedef Cell = (int, int);

String coordinates(Fix p) => '${p.lat},${p.lon}';
double separation(Fix a, Fix b) =>
    Geolocator.distanceBetween(a.lat, a.lon, b.lat, b.lon);

class RoadRoute {
  final double metres;
  final double seconds;
  final List<Fix> points;
  RoadRoute(this.metres, this.seconds, this.points);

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
Future<RoutePlan> chooseRoute(List<RoadRoute> routes,
    Future<Uint8List?> Function(int, int)? fetch) async {
  final direct = routes.first;
  RoutePlan fallback(String reason) => RoutePlan(direct, direct, reason);
  if (fetch == null) {
    return fallback('No regional coverage available. Using direct route.');
  }
  final candidates = [direct, ...routes.skip(1).where((r) => r.near(direct))];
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
      best == direct
          ? 'Direct route is best for unchecked cells.'
          : '${score(best) - score(direct)} more unchecked cells than direct (estimated).');
}

Future<List<RoadRoute>> roadRoutes(Fix a, Fix b) async {
  final uri = Uri.https('router.project-osrm.org',
      '/route/v1/driving/${a.lon},${a.lat};${b.lon},${b.lat}', {
    'alternatives': '3',
    'overview': 'full',
    'geometries': 'geojson',
    'radiuses': '500;500'
  });
  final response = await http.get(uri, headers: {
    'User-Agent': 'MeshMapper-AA/1.0 (local route preview)'
  }).timeout(const Duration(seconds: 15));
  if (response.statusCode != 200) {
    throw const FormatException('No driving route');
  }
  final routes = jsonDecode(response.body)['routes'] as List;
  if (routes.isEmpty) throw const FormatException('No driving route');
  return [
    for (final r in routes)
      RoadRoute((r['distance'] as num).toDouble(),
          (r['duration'] as num).toDouble(), [
        for (final pair in r['geometry']['coordinates'])
          (lat: (pair[1] as num).toDouble(), lon: (pair[0] as num).toDouble())
      ])
  ];
}

// In-memory preview shared with the projected screen, never persisted.
RoadRoute? projectedRoute;
