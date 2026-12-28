import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import '../utils/mvt_cells.dart';
import 'coverage_tile_refresh.dart';
import 'server_config.dart';

String coverageTemplate(
    String zone, int gridSize, Map<String, String>? radio, int? recentDays) {
  // Display every recent result. Only the Smart Pinging lookup filters types.
  final recentSuffix = recentDays == null ? '' : '&f_days=$recentDays';
  // The preset filter (f_freq, f_bw, f_sf; never f_cr) so the overlay
  // paints the preset the radio is on, or was last on. Values are digits
  // and dots, so no encoding. Absent = the region's default layer.
  final radioFilter = radio;
  final radioSuffix = radioFilter == null
      ? ''
      : '&f_freq=${radioFilter['f_freq']}&f_bw=${radioFilter['f_bw']}&f_sf=${radioFilter['f_sf']}';

  return '${ServerConfig.regionUrl(zone)}/vector_tile.php?z={z}&x={x}&y={y}&gsize=$gridSize&cf=$kCoverageTileFormat$radioSuffix$recentSuffix';
}

typedef MapTile = ({int z, int x, int y});
typedef CoverageFetch = Future<Uint8List?> Function(
    CoverageRefreshContext, MapTile);

// MapLibre uses 512 logical pixels per world tile. Reduce the source zoom
// for large viewports to bound the number of simultaneous tile requests.
Set<MapTile> coverageTiles(
    double lat, double lon, double zoom, double width, double height) {
  final radians = lat.clamp(-85.051128, 85.051128) * math.pi / 180;
  final u = (lon + 180) / 360;
  final v = (1 - math.log(math.tan(math.pi / 4 + radians / 2)) / math.pi) / 2;
  final world = 512 * math.pow(2, zoom);
  for (var z = zoom.floor().clamp(2, 14); z >= 2; z--) {
    final n = 1 << z;
    final left = ((u - width / 2 / world) * n).floor();
    final right = ((u + width / 2 / world) * n).floor();
    final top = ((v - height / 2 / world) * n).floor().clamp(0, n - 1);
    final bottom = ((v + height / 2 / world) * n).floor().clamp(0, n - 1);
    if (z > 2 && (right - left + 1) * (bottom - top + 1) > 9) continue;
    return {
      for (var x = left; x <= math.min(right, left + n - 1); x++)
        for (var y = top; y <= bottom; y++) (z: z, x: x % n, y: y)
    };
  }
  return {};
}

class MapCoverage {
  MapCoverage(this.fetch);
  final CoverageFetch fetch;
  final _cache = <(int, CoverageRefreshContext, MapTile),
      ({DateTime until, Future<List<CoverageCell>> value})>{};

  Future<List<CoverageCell>> _load(CoverageRefreshContext scope, MapTile tile) {
    final key = (ServerConfig.revision.value, scope, tile);
    final entry = _cache[key];
    if (entry != null && entry.until.isAfter(DateTime.now())) {
      return entry.value;
    }
    final future = fetch(scope, tile).then((bytes) {
      if (bytes == null) {
        _cache.remove(key);
        throw StateError('Coverage tile unavailable');
      }
      return bytes.isEmpty ? <CoverageCell>[] : decodeCoverageCells(bytes);
    });
    _cache[key] =
        (until: DateTime.now().add(const Duration(minutes: 5)), value: future);
    while (_cache.length > 48) {
      _cache.remove(_cache.keys.first);
    }
    return future;
  }

  Future<List<CoverageCell>> load(
      CoverageRefreshContext scope, Set<MapTile> tiles) async {
    final result = <(int, int, int?), CoverageCell>{};
    final groups = await Future.wait(tiles.map((tile) => _load(scope, tile)));
    for (final group in groups) {
      for (final c in group) {
        result[(c.i, c.j, c.k)] = c;
      }
    }
    return result.values.toList();
  }
}

Map<String, dynamic> coverageGeoJson(
    Iterable<CoverageCell> cells, int gridSize) {
  final features = <Map<String, dynamic>>[];
  for (final c in cells) {
    final b = c.bounds(gridSize);
    final x = b[1], y = b[0], right = x + b[3], top = y + b[2];
    features.add({
      'type': 'Feature',
      'properties': {'st': c.st, 'i': c.i, 'j': c.j, if (c.k != null) 'k': c.k},
      'geometry': {
        'type': 'Polygon',
        'coordinates': [
          [
            [x, y],
            [right, y],
            [right, top],
            [x, top],
            [x, y]
          ]
        ]
      }
    });
  }
  return {'type': 'FeatureCollection', 'features': features};
}
