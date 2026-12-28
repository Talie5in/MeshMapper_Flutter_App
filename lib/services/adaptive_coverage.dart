part of 'wardrive_route.dart';

int lookaheadMetres(double speed) {
  final kmh = speed.isFinite ? speed * 3.6 : 0;
  return kmh <= 50
      ? 1000
      : kmh <= 80
          ? 2000
          : 3000;
}

Cell _cell(Fix p) {
  final s = kCoverageGridSteps[300]!;
  return ((p.lat / s.first).floor(), (p.lon / s.last).floor());
}

Fix _centre(Cell cell) {
  final s = kCoverageGridSteps[300]!;
  return (lat: (cell.$1 + .5) * s.first, lon: (cell.$2 + .5) * s.last);
}

// Interpolate by distance along the road, including bends and long segments.
Fix _at(RoadRoute road, double distance) {
  final offsets = road.offsets;
  final metres = distance * offsets.last / road.metres;
  int low = 0, high = offsets.length - 1;
  while (high - low > 1) {
    final mid = (low + high) ~/ 2;
    if (offsets[mid] <= metres) {
      low = mid;
    } else {
      high = mid;
    }
  }
  final a = road.points[low], b = road.points[high];
  final t =
      ((metres - offsets[low]) / math.max(.001, offsets[high] - offsets[low]))
          .clamp(0.0, 1.0);
  return (lat: a.lat + t * (b.lat - a.lat), lon: a.lon + t * (b.lon - a.lon));
}

typedef DetourLookup = Future<RoadRoute> Function(Fix, Fix, List<Fix>);

Future<RoadRoute> _lookup(Fix a, Fix b, List<Fix> via) async =>
    (await roadRoutes(a, b, via: via, shaping: true)).first;

class AdaptiveCoverage {
  AdaptiveCoverage(this.direct, this.initial, {this.lookup = _lookup})
      : extraMetres = math.max(0, initial.metres - direct.metres),
        extraSeconds = math.max(0, initial.seconds - direct.seconds);
  final RoadRoute direct, initial;
  final DetourLookup lookup;
  double extraMetres, extraSeconds;
  final _attempted = <Cell>{};
  final _visited = <Cell>{};
  final _tiles = <({int x, int y}), ({DateTime expires, Set<Cell> cells})>{};
  Object? _scope;
  DateTime? lastQuery;
  double lastScan = -250;
  int horizon = 0;
  bool busy = false;
  String status = '';

  bool fits(double distance, double time) =>
      extraMetres + math.max(0, distance) <=
          math.min(5000, direct.metres * .10) &&
      extraSeconds + math.max(0, time) <= 600;

  Future<RoadRoute?> scan({
    required RoadRoute road,
    required double progress,
    required double elapsed,
    required double speed,
    required DateTime now,
    required Object scope,
    required Future<Uint8List?> Function(int, int) fetch,
    required bool Function() current,
    bool preview = false,
    Iterable<Fix> observations = const [],
  }) async {
    final ahead = lookaheadMetres(speed);
    if (!preview) _visited.add(_cell(_at(road, progress)));
    if (direct.metres > 100000 || road.metres - progress < 850) {
      status = 'Adaptive search needs 850 m remaining on a trip up to 100 km.';
      return null;
    }
    if (busy ||
        (progress - lastScan < 250 && ahead == horizon && scope == _scope)) {
      return null;
    }
    if (_scope != scope) {
      _tiles.clear();
      _scope = scope;
    }
    lastScan = progress;
    horizon = ahead;
    busy = true;
    try {
      final length = math.min(ahead.toDouble(), road.metres - progress - 100);
      final lead = math.max(170.0, speed * 14);
      final start = _at(road, progress);
      final rejoin = _at(road, progress + length);
      final nearby = <Cell>{};
      final targets = <Cell>{};
      for (double d = 0; d <= length; d += 75) {
        final p = _at(road, progress + d);
        final c = _cell(p);
        for (int i = -2; i <= 2; i++) {
          for (int j = -2; j <= 2; j++) {
            final cell = (c.$1 + i, c.$2 + j);
            final q = _centre(cell);
            if (separation(p, q) > 500) continue;
            nearby.add(cell);
            if (d >= lead + 120 &&
                d <= length - 150 &&
                separation(start, q) > lead + 100 &&
                separation(rejoin, q) > 140) {
              targets.add(cell);
            }
          }
        }
      }
      final tiles = {
        for (final c in nearby)
          recentCoverageTile(_centre(c).lat, _centre(c).lon)
      };
      if (tiles.length > 12) return null;
      final checked = <Cell>{..._visited, ...observations.map(_cell)};
      for (final t in tiles) {
        if (!current()) return null;
        var entry = _tiles[t];
        if (entry == null || !entry.expires.isAfter(now)) {
          final bytes = await fetch(t.x, t.y);
          if (bytes == null) throw const FormatException();
          final cells = <Cell>{};
          if (bytes.isNotEmpty) {
            for (final c in decodeCoverageCells(bytes)) {
              if (c.isBlock) throw const FormatException();
              cells.add((c.i, c.j));
            }
          }
          entry = (expires: now.add(const Duration(minutes: 5)), cells: cells);
          _tiles[t] = entry;
          if (_tiles.length > 48) _tiles.remove(_tiles.keys.first);
        }
        checked.addAll(entry.cells);
      }
      if (!current()) return null;
      final gaps = nearby.difference(checked);
      // Count only the upcoming section. The visible corridor can also
      // contain parallel streets from earlier or later in this journey.
      Set<Cell> section(RoadRoute route, double from, double metres) => {
            for (double d = 0; d < metres; d += 60) _cell(_at(route, from + d)),
            _cell(_at(route, from + metres))
          };
      final original = section(road, progress, length).intersection(gaps);
      targets.removeAll(road.cells);
      targets.removeAll(_attempted);
      targets.retainAll(gaps);
      final label = 'Next ${(length / 1000).toStringAsFixed(1)} km';
      status =
          '$label · ${original.length} potentially unchecked cells on route.';
      if (targets.isEmpty ||
          (lastQuery != null && now.difference(lastQuery!).inSeconds < 60)) {
        return null;
      }
      // Prefer an unchecked cluster over an isolated cell. Road snapping and
      // the comparison below determine whether the detour actually helps.
      int rank(Cell c) => targets
          .where((n) => (n.$1 - c.$1).abs() <= 1 && (n.$2 - c.$2).abs() <= 1)
          .length;
      final goal = targets.reduce((a, b) => rank(a) >= rank(b) ? a : b);
      _attempted.add(goal);
      lastQuery = now;
      final anchor = _at(road, progress + lead);
      final next = await lookup(
          start, road.points.last, [anchor, _centre(goal), rejoin]);
      if (!current()) return null;
      final added = next.metres - (road.metres - progress);
      final delay = next.seconds - (road.seconds - elapsed);
      if (!fits(added, delay) || next.metres > 105000) {
        status += ' Detour exceeds the remaining budget.';
        return null;
      }
      final joinIndex =
          next.points.indexWhere((p) => separation(p, rejoin) < 60);
      if (joinIndex < 1) return null;
      final joinDistance = next.offsets[joinIndex] *
          next.metres /
          math.max(1, next.offsets.last);
      final local = section(next, 0, joinDistance);
      final gain = local.intersection(gaps).length - original.length;
      if (gain < 1 ||
          !local.contains(goal) ||
          separation(next.points.last, road.points.last) > 50 ||
          separation(next.points.first, start) > 50 ||
          !next.near(direct) ||
          [for (double d = 0; d <= lead; d += 40) d].any(
              (d) => separation(_at(next, d), _at(road, progress + d)) > 35)) {
        status += ' No better road route within limits.';
        return null;
      }
      extraMetres += math.max(0, added);
      extraSeconds += math.max(0, delay);
      status =
          '$label · ${original.length} → ${original.length + gain} potentially unchecked cells.';
      lastScan = 0;
      return next;
    } catch (_) {
      status =
          'Local coverage or detour unavailable. Keeping the current route.';
      return null;
    } finally {
      busy = false;
    }
  }
}
