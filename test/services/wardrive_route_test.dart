import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_mapper/services/wardrive_route.dart';

void main() {
  const a = (lat: -34.9, lon: 138.6), b = (lat: -34.9, lon: 138.65);
  final direct = RoadRoute(5000, 500, [a, b]);
  final short = RoadRoute(5250, 610, [a, (lat: -34.895, lon: 138.625), b]);
  test('distance, time and corridor are independent caps', () {
    expect(short.near(direct), isTrue);
    expect(RoadRoute(5501, 500, [a, b]).near(direct), isFalse);
    expect(RoadRoute(305000, 500, [a, b]).near(direct), isFalse);
    expect(RoadRoute(5000, 1101, [a, b]).near(direct), isFalse);
    expect(
        RoadRoute(5400, 500, [a, (lat: -34.88, lon: 138.625), b]).near(direct),
        isFalse);
    expect(RoadRoute(86000, 500, [a, b]).near(RoadRoute(80000, 500, [a, b])),
        isFalse);
  });
  test('unknown coverage and ties leave the direct route selected', () async {
    expect((await chooseRoute([direct, short], (x, y) async => null)).chosen,
        direct);
    expect(
        (await chooseRoute([direct, direct], (x, y) async => Uint8List(0)))
            .chosen,
        direct);
  });
  test('known empty tiles favour more unique unchecked cells', () async {
    final plan =
        await chooseRoute([direct, short], (x, y) async => Uint8List(0));
    expect(plan.chosen, short);
    expect(
        plan.chosen
            .mapsUrl(via: true, fromGps: true)
            .queryParameters['waypoints']!
            .split('|'),
        hasLength(3));
    expect(
        direct
            .mapsUrl(via: false, fromGps: false)
            .queryParameters
            .containsKey('waypoints'),
        isFalse);
  });
}
