import 'package:flutter/services.dart';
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
    expect(initial['maneuver'],
        {'type': 'turn', 'modifier': 'left', 'road': 'King St'});
    expect(guide.update((lat: -0.002, lon: 0.0), now),
        isNot(contains('maneuver')));
    final halfway = guide.update((lat: 0.0, lon: .005), now);
    expect(halfway['distance'], closeTo(550, 1));
    expect(halfway['seconds'], 250);
    expect(guide.update(b, now)['cue'], 'Arrive at destination');
    expect(guide.update(c, now)['cue'], 'Arrived');
    expect(guide.update(c, now)['maneuver'], {'type': 'arrive'});
    expect(guide.arrived, isTrue);
  });
  test('loop start does not count as arrival and budget is enforced', () {
    final loop = RoadRoute(3800, 400, [
      a,
      b,
      c,
      a
    ], [
      const RoadStep(3800, 400, 'Finish', {'type': 'arrive'})
    ]);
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
  test('follow the circulating arc and retain exit number across the channel',
      () {
    final steps = parseRoadRoute({
      'distance': 200,
      'duration': 30,
      'geometry': {
        'coordinates': [
          [0, 0],
          [.002, 0]
        ]
      },
      'legs': [
        {
          'steps': [
            {
              'maneuver': {'type': 'depart'},
              'distance': 90,
              'duration': 10
            },
            {
              'maneuver': {'type': 'roundabout', 'exit': 2},
              'driving_side': 'right',
              'geometry': {
                'coordinates': [
                  [0, 0],
                  [0, .001],
                  [.001, .001]
                ]
              },
              'distance': 20,
              'duration': 10
            },
            {
              'maneuver': {'type': 'exit roundabout', 'exit': 2},
              'driving_side': 'right',
              'name': 'High Road',
              'distance': 90,
              'duration': 10
            },
            {
              'maneuver': {'type': 'arrive', 'modifier': 'left'},
              'distance': 0,
              'duration': 0
            },
          ]
        }
      ]
    });
    final guide = DriveGuide(steps);
    const codec = StandardMessageCodec();
    final message =
        codec.decodeMessage(codec.encodeMessage(guide.update(a, now))) as Map;
    expect(message['cue'], 'Roundabout · exit 2');
    expect(message['maneuver']['clockwise'], true);
    expect(message['maneuver']['exit'], 2);
    final exit = guide.update((lat: 0.0, lon: .001), now)['maneuver'] as Map;
    expect(exit['type'], 'exit roundabout');
    expect(exit['clockwise'], true);
    expect(exit['road'], 'High Road');
    expect(steps.steps.last.maneuver, {'type': 'arrive', 'modifier': 'left'});
  });

  test('counterclockwise arc and fallback when geometry is missing', () {
    final route = parseRoadRoute({
      'distance': 300,
      'duration': 30,
      'geometry': {
        'coordinates': [
          [0, 0],
          [.003, 0]
        ]
      },
      'legs': [
        {
          'steps': [
            {
              'maneuver': {'type': 'rotary'},
              'driving_side': 'left',
              'geometry': {
                'coordinates': [
                  [0, 0],
                  [0, .001],
                  [-.001, .001]
                ]
              },
              'distance': 100,
              'duration': 10
            },
            {
              'maneuver': {'type': 'roundabout turn', 'exit': 1},
              'driving_side': 'left',
              'distance': 100,
              'duration': 10
            },
            {
              'maneuver': {'type': 'roundabout', 'exit': 0},
              'driving_side': 'right',
              'distance': 100,
              'duration': 10
            },
          ]
        }
      ]
    });
    expect(route.steps.map((s) => s.maneuver['clockwise']),
        [false, true, false, null]);
    expect(route.steps[2].maneuver, isNot(contains('exit')));
  });
}
