import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_mapper/services/map_coverage.dart';

void main() {
  const scope = (host: 'sea', gridSize: 300, radioKey: null, recentDays: null);
  test('two views share downloads and duplicated edge cells are not stacked',
      () async {
    var calls = 0;
    final cache = MapCoverage((context, tile) async {
      calls++;
      return File('test/fixtures/coverage_cf2_z10_sea_164_357_gsize300.mvt')
          .readAsBytes();
    });
    const tile = (z: 10, x: 164, y: 357);
    final results = await Future.wait([
      cache.load(scope, {tile}),
      cache.load(scope, {tile})
    ]);
    expect(calls, 1);
    expect(results.first, isNotEmpty);
    final adjacent = await cache.load(scope, {tile, (z: 10, x: 165, y: 357)});
    expect(adjacent.length, results.first.length);
    final geo = coverageGeoJson(adjacent, 300);
    expect(geo['features'].first['properties']['st'], adjacent.first.st);
    expect(geo['features'].first['geometry']['coordinates'][0], hasLength(5));
    await cache.load(
        (host: 'sea', gridSize: 300, radioKey: null, recentDays: 14), {tile});
    expect(calls, 3);
  });
  test('viewport wraps across the date line and overzooms at 14', () {
    final tiles = coverageTiles(0, 179.99999, 17, 800, 400);
    expect(tiles.map((t) => t.x), containsAll([0, 16383]));
    expect(tiles.every((t) => t.z == 14), isTrue);
  });
  test('unavailable data is not cached as an empty tile', () async {
    var calls = 0;
    final cache = MapCoverage((scope, tile) async {
      calls++;
      return null;
    });
    for (var i = 0; i < 2; i++) {
      await expectLater(
          cache.load(scope, {(x: 0, y: 0, z: 2)}), throwsStateError);
    }
    expect(calls, 2);
  });
}
