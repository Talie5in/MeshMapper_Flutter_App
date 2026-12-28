import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_mapper/services/live_speed_limits.dart';

void main() {
  test('parse only fixed mapped road speeds', () {
    expect(postedKmh({'maxspeed': '30 mph'}), closeTo(48.28032, 0.0001));
    expect(postedKmh({'maxspeed': '80'}), 80);
    expect(postedKmh({'maxspeed': '60 km/h'}), 60);
    for (final value in ['signals', 'none', '50;90', 'DE:urban', 'walk']) {
      expect(postedKmh({'maxspeed': value}), isNull);
    }
    expect(postedKmh({'maxspeed': '50', 'maxspeed:conditional': '30 @ (...)'}),
        isNull);
    expect(postedKmh({'maxspeed': '50', 'maxspeed:forward': '60'}), isNull);
  });
  const a = (lat: 0.0, lon: 0.0, endLat: 0.0, endLon: 0.002, limit: 50.0);
  const b = (lat: 0.0001, lon: 0.0, endLat: 0.0001, endLon: 0.002, limit: 80.0);
  test('hide conflicting roads and poor fixes', () {
    expect(matchRoad([a, b], 0, .001, 4), 50);
    expect(matchRoad([a, b], .0001, .001, 4), 80);
    expect(matchRoad([a, b], .00005, .001, 4), isNull);
    expect(matchRoad([a, b], 0, .001, 25), isNull);
    expect(matchRoad([a, b], .002, .001, 4), isNull);
  });
  test('rounded tile queries are cached, rate limited and expire', () async {
    int calls = 0;
    final service = LiveSpeedLimits(fetch: (area) async {
      calls++;
      return [a];
    });
    final now = DateTime.utc(2026);
    expect(service.read(0, .001, 3, now), isNull);
    await Future<void>.delayed(Duration.zero);
    expect(service.read(0, .001, 3, now), 50);
    expect(service.read(1, 1, 3, now), isNull);
    expect(calls, 1);
    expect(
        service.read(0, .001, 3, now.add(const Duration(minutes: 16))), isNull);
    expect(calls, 2);
    service.clear();
    await Future<void>.delayed(Duration.zero);
    expect(service.read(0, .001, 3, now), isNull);
  });
  test('clip geometry at gaps without connecting unrelated segments', () {
    expect(
        parseRoads(
            '{"elements":[{"tags":{"maxspeed":"30 mph"},"geometry":[{"lat":0,"lon":0},null,{"lat":1,"lon":1}]}]}'),
        isEmpty);
  });
}
