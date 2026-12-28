import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_mapper/services/wardrive_route.dart';

void main() {
  final now = DateTime.utc(2026);
  const a = (lat: -34.9001, lon: 138.60), b = (lat: -34.9001, lon: 138.70);
  final direct = RoadRoute(separation(a, b), 700, [a, b]);
  late AdaptiveCoverage scan;
  late int requests, tiles;
  late bool valid, missing;
  late double surcharge;
  setUp(() {
    requests = tiles = 0;
    valid = true;
    missing = false;
    surcharge = 0;
    scan = AdaptiveCoverage(direct, direct, lookup: (start, end, via) async {
      requests++;
      final points = [start, ...via, end];
      double distance = surcharge;
      for (int i = 1; i < points.length; i++) {
        distance += separation(points[i - 1], points[i]);
      }
      return RoadRoute(distance, 740, points);
    });
  });
  Future<RoadRoute?> check(
          {double speed = 0, double progress = 0, int seconds = 0}) =>
      scan.scan(
          road: direct,
          progress: progress,
          elapsed: 0,
          speed: speed,
          now: now.add(Duration(seconds: seconds)),
          scope: 'zone',
          fetch: (x, y) async {
            tiles++;
            return missing ? null : Uint8List(0);
          },
          current: () => valid,
          preview: seconds == 0);

  test('speed thresholds are in km/h and non-finite speed is conservative', () {
    for (final speed in [0.0, 50 / 3.6, double.nan, -1.0]) {
      expect(lookaheadMetres(speed), 1000);
    }
    expect(lookaheadMetres(51 / 3.6), 2000);
    expect(lookaheadMetres(80 / 3.6), 2000);
    expect(lookaheadMetres(81 / 3.6), 3000);
  });
  test('a single direct road can gain a useful detour', () async {
    final result = await check();
    expect(requests, 1);
    expect(result, isNotNull, reason: scan.status);
    expect(result!.points.last, b);
    expect(result.cells.length, greaterThan(direct.cells.length));
    expect(scan.extraMetres, greaterThan(0));
    expect(scan.fits(direct.metres * .10, 0), isFalse);
    expect(scan.fits(0, 600), isFalse);
  });
  test('movement or a speed change triggers a scan but not a request burst',
      () async {
    await check();
    final initial = tiles;
    await check(progress: 249, seconds: 20);
    expect(tiles, initial);
    await check(speed: 16, progress: 250, seconds: 30);
    expect(scan.horizon, 2000);
    expect(requests, 1);
    await check(speed: 30, progress: 510, seconds: 61);
    expect(scan.horizon, 3000);
    expect(requests, 2);
  });
  test('missing data or cancelled work never submits a waypoint', () async {
    missing = true;
    expect(await check(), isNull);
    valid = false;
    expect(await check(progress: 300, seconds: 61), isNull);
    expect(requests, 0);
  });
  test('an excessive detour is discarded', () async {
    surcharge = 300000;
    expect(await check(), isNull);
    expect(requests, 1);
    expect(scan.extraMetres, 0);
  });
}
