import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

const speedEndpoint = String.fromEnvironment('SPEED_OVERPASS_URL',
    defaultValue: 'https://overpass-api.de/api/interpreter');
const liveSpeedKey = 'aa.liveSpeedLimits';
const speedSideKey = 'aa.speedSide';
const speedUnitKey = 'aa.speedUnit';

double? postedKmh(Map tags) {
  if (tags.keys.any((k) =>
          k.toString().startsWith('maxspeed:') &&
          !['maxspeed:type', 'maxspeed:source'].contains(k)) ||
      ['variable', 'signals'].contains(tags['maxspeed:type']) ||
      tags.containsKey('school_zone')) {
    return null;
  }
  final m = RegExp(r'^(\d{1,3})(?:\s*(mph|km/h|kmh|kph))?$')
      .firstMatch((tags['maxspeed'] ?? '').toString().toLowerCase().trim());
  if (m == null) return null;
  final value = int.parse(m[1]!) * (m[2] == 'mph' ? 1.609344 : 1.0);
  return value >= 1 && value <= 200 ? value : null;
}

typedef Segment = ({
  double lat,
  double lon,
  double endLat,
  double endLon,
  double? limit
});
List<Segment> parseRoads(String body) {
  final data = jsonDecode(body) as Map;
  if (data.containsKey('remark')) {
    throw const FormatException('Incomplete roads');
  }
  final result = <Segment>[];
  for (final way in data['elements']) {
    final limit = postedKmh(way['tags'] as Map);
    final line = way['geometry'] as List;
    for (int i = 1; i < line.length; i++) {
      final a = line[i - 1], b = line[i];
      if (a == null || b == null) continue;
      result.add((
        lat: (a['lat'] as num).toDouble(),
        lon: (a['lon'] as num).toDouble(),
        endLat: (b['lat'] as num).toDouble(),
        endLon: (b['lon'] as num).toDouble(),
        limit: limit
      ));
    }
  }
  return result;
}

double? matchRoad(
    List<Segment> roads, double lat, double lon, double accuracy) {
  if (!(accuracy > 0 && accuracy <= 15)) return null;
  final scale = 111320 * math.cos(lat * math.pi / 180);
  double nearest = double.infinity, conflict = double.infinity;
  double? limit;
  for (final r in roads) {
    if ((r.lat - lat) * (r.endLat - lat) > 0 &&
        (r.lat - lat).abs() > .0003 &&
        (r.endLat - lat).abs() > .0003) {
      continue;
    }
    final x = (r.lon - lon) * scale, y = (r.lat - lat) * 111320;
    final dx = (r.endLon - r.lon) * scale, dy = (r.endLat - r.lat) * 111320;
    final t = (-(x * dx + y * dy) / math.max(.00001, dx * dx + dy * dy))
        .clamp(0.0, 1.0);
    final a = x + t * dx, b = y + t * dy;
    final distance = math.sqrt(a * a + b * b);
    if (distance < nearest) {
      if (r.limit != limit) conflict = nearest;
      nearest = distance;
      limit = r.limit;
    } else if (r.limit != limit) {
      conflict = math.min(conflict, distance);
    }
  }
  return nearest <= 12 && conflict > nearest + math.max(6, accuracy)
      ? limit
      : null;
}

typedef Area = (int, int);
Future<List<Segment>> fetchRoads(Area area) async {
  // Send only a rounded area, never the device ID, route, or exact fix.
  final lat = area.$1 / 100, lon = area.$2 / 100;
  final box = [
    math.max(-90.0, lat - .004),
    math.max(-180.0, lon - .004),
    math.min(90.0, lat + .014),
    math.min(180.0, lon + .014)
  ].map((n) => n.toStringAsFixed(3)).join(',');
  final query =
      '[out:json][timeout:12];way["highway"~"^(motorway|trunk|primary|secondary|tertiary|residential|unclassified|living_street|service|track|road)(_link)?\$"]($box);out tags geom($box);';
  final response = await http.post(Uri.parse(speedEndpoint),
      headers: {'User-Agent': 'MeshMapper-AA/1.0 (OpenStreetMap road limits)'},
      body: {'data': query}).timeout(const Duration(seconds: 16));
  if (response.statusCode != 200 || response.bodyBytes.length > 6000000) {
    throw const FormatException('Road data unavailable');
  }
  return compute(parseRoads, utf8.decode(response.bodyBytes));
}

class LiveSpeedLimits {
  LiveSpeedLimits({this.fetch = fetchRoads});
  final Future<List<Segment>> Function(Area) fetch;
  final _cache = <Area, ({DateTime until, List<Segment> roads})>{};
  bool _busy = false;
  DateTime _next = DateTime(0);
  int _generation = 0;
  void clear() {
    _generation++;
    _cache.clear();
  }

  double? read(double lat, double lon, double accuracy, DateTime now) {
    if (!(accuracy > 0 && accuracy <= 15)) return null;
    final area = ((lat * 100).floor(), (lon * 100).floor());
    _cache.removeWhere((_, v) => !v.until.isAfter(now));
    if (!_cache.containsKey(area) && !_busy && !now.isBefore(_next)) {
      _busy = true;
      _next = now.add(const Duration(seconds: 30));
      final id = _generation;
      fetch(area).then((roads) {
        if (id != _generation) return;
        _cache[area] =
            (until: now.add(const Duration(minutes: 15)), roads: roads);
        if (_cache.length > 8) _cache.remove(_cache.keys.first);
      }).catchError((Object error) {
        _next = now.add(const Duration(minutes: 2));
      }).whenComplete(() {
        _busy = false;
      });
    }
    // Reuse overlapping data while loading the next area, away from its edge.
    for (final key in [area, ..._cache.keys]) {
      final item = _cache[key];
      if (item != null &&
          (lat - key.$1 / 100 - .005).abs() < .008 &&
          (lon - key.$2 / 100 - .005).abs() < .008) {
        return matchRoad(item.roads, lat, lon, accuracy);
      }
    }
    return null;
  }
}
