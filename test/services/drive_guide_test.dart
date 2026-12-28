import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_mapper/services/wardrive_route.dart';

void main() {
  const a = (lat: 0.0, lon: 0.0),
      b = (lat: 0.0, lon: 0.01),
      c = (lat: 0.01, lon: 0.01);
  final now = DateTime.utc(2026);
  final route = parseRoadRoute({
    'distance': 2200,
    'duration': 300,
    'geometry': {
      'coordinates': [
        [0, 0],
        [.01, 0],
        [.01, .01]
      ]
    },
    'legs': [
      {
        'steps': [
          {
            'distance': 1100,
            'duration': 100,
            'maneuver': {'type': 'depart'}
          },
          {
            'distance': 1100,
            'duration': 200,
            'name': 'King St',
            'maneuver': {'type': 'turn', 'modifier': 'left'}
          },
          {
            'distance': 0,
            'duration': 0,
            'maneuver': {'type': 'arrive'}
          }
        ]
      }
    ]
  });
  test('route progress uses distance along roads and per-step times', () {
    final guide = DriveGuide(route);
    final initial = guide.update(a, now);
    expect(initial['cue'], 'Turn left · King St');
    expect(initial['stepSeconds'], 100);
    final halfway = guide.update((lat: 0.0, lon: .005), now);
    expect(halfway['distance'], closeTo(550, 1));
    expect(halfway['seconds'], 250);
    expect(guide.update(b, now)['cue'], 'Arrive at destination');
    expect(guide.update(c, now)['cue'], 'Arrived');
    expect(guide.arrived, isTrue);
  });
  test('loop start does not count as arrival and budget is enforced', () {
    final loop = RoadRoute(
        3800, 400, [a, b, c, a], [(at: 3800, elapsed: 400, cue: 'Finish')]);
    expect(fitsLoop(loop, a, 5000), isTrue);
    expect(fitsLoop(loop, a, 3000), isFalse);
    expect(fitsLoop(route, a, 5000), isFalse);
    final g = DriveGuide(loop);
    g.update(a, now);
    expect(g.arrived, isFalse);
    g.update(b, now);
    g.update(c, now);
    g.update(a, now);
    expect(g.arrived, isTrue);
  });
  test(
      'off-route suppresses stale cues, rerouting requires consent and sustained deviation',
      () async {
    const off = (lat: -0.002, lon: 0.0);
    int calls = 0;
    Future<List<RoadRoute>> fetch(Fix from, Fix to) async {
      calls++;
      return [
        RoadRoute(300000, 30000, [from, to])
      ];
    }

    addTearDown(() => activeGuide = null);
    for (final optIn in [false, true]) {
      final g = DriveGuide(route, reroute: optIn, fetch: fetch);
      activeGuide = g;
      expect(g.update(off, now)['off'], true);
      await g.checkReroute(off, now.add(const Duration(seconds: 5)));
      expect(calls, 0);
      await g.checkReroute(off, now.add(const Duration(seconds: 11)));
      expect(calls, optIn ? 1 : 0);
      expect(activeGuide, same(g));
      await g.checkReroute(off, now.add(const Duration(seconds: 15)));
      expect(calls, optIn ? 1 : 0);
      expect(g.update(a, now).containsKey('off'), false);
    }
  });
}
