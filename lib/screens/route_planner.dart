import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../providers/app_state_provider.dart';
import '../services/car_map.dart';
import '../services/car_preferences.dart';
import '../services/wardrive_route.dart';

class RoutePlanner extends StatefulWidget {
  const RoutePlanner({super.key});

  static ModalRoute<dynamic>? _route;
  static bool get isOpen => _route?.isCurrent == true;

  static bool showOnPhone(NavigatorState? navigator,
      {AppStateProvider? state}) {
    if (state != null &&
        (!carConnected.value || !canPlanFromCar(state, DateTime.now()))) {
      return false;
    }
    if (navigator == null || !navigator.mounted) return false;
    if (isOpen) return true;
    // Avoid stacking planners or closing another dialog over a draft.
    if (_route?.isActive == true) return false;
    final page = MaterialPageRoute<void>(builder: (_) => const RoutePlanner());
    _route = page;
    final closed = navigator.push(page);
    if (state != null) {
      // Remove only this route, including when another dialog is over it.
      void check() {
        if (page.isActive &&
            (!carConnected.value || !stationaryCarFix(state, DateTime.now()))) {
          navigator.removeRoute(page);
        }
      }

      final timer = Timer.periodic(const Duration(seconds: 1), (_) => check());
      carConnected.addListener(check);
      closed.whenComplete(() {
        timer.cancel();
        carConnected.removeListener(check);
      });
    }
    return true;
  }

  @override
  State<RoutePlanner> createState() => _RoutePlannerState();
}

class _RoutePlannerState extends State<RoutePlanner> {
  ModalRoute<dynamic>? _page;
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _page = ModalRoute.of(context);
    RoutePlanner._route = _page;
  }

  @override
  void dispose() {
    if (RoutePlanner._route == _page) RoutePlanner._route = null;
    super.dispose();
  }

  String origin = '', destination = '', summary = '';
  bool busy = false, reroute = false, liveCoverage = false;
  static AdaptiveCoverage? adaptive;
  static RoutePlan? plan;
  static String mode = 'Coverage';
  double budget = 10;
  bool get loop => mode == 'Explore';

  static bool via = false, fromGps = false;

  Future<(Fix, String)> resolve(String text) async {
    final parts = text.split(',');
    final lat = double.tryParse(parts.first);
    final lon = parts.length == 2 ? double.tryParse(parts.last) : null;
    if (lat != null && lon != null && lat.abs() <= 90 && lon.abs() <= 180) {
      return ((lat: lat, lon: lon), text);
    }
    final match = await const MethodChannel('meshmapper/places')
        .invokeListMethod<Object?>('resolve', text)
        .timeout(const Duration(seconds: 12));
    if (match == null) {
      throw const FormatException('Place not found. Try latitude, longitude.');
    }
    return (
      (lat: match[0] as double, lon: match[1] as double),
      match[2] as String? ?? text
    );
  }

  void reset() {
    activeGuide = null;
    adaptive = null;
    plan = null;
    projectedRoute = null;
    summary = '';
  }

  Future<void> calculate() async {
    final state = context.read<AppStateProvider>();
    setState(() {
      reset();
      busy = true;
    });
    try {
      final gps = state.currentPosition;
      if (origin.isEmpty && (!state.hasGpsLock || gps == null)) {
        throw const FormatException('Enter a starting point or wait for GPS.');
      }
      final a = origin.isEmpty
          ? ((lat: gps!.latitude, lon: gps.longitude), 'Current location')
          : await resolve(origin);
      final b = loop ? a : await resolve(destination);
      if (!mounted) return;
      final routes = loop
          ? await exploreRoutes(a.$1, budget * 1000)
          : await roadRoutes(a.$1, b.$1);
      if (!mounted) return;
      final host = state.coverageHostCode;
      var result = mode != 'Fastest'
          ? await chooseRoute(
                  routes,
                  host == null || state.offlineMode
                      ? null
                      : (x, y) => state.routeTile(host, x, y),
                  loop: loop)
              .timeout(const Duration(seconds: 35),
                  onTimeout: () => RoutePlan(routes.first, routes.first,
                      'Coverage timed out. Using first route.'))
          : RoutePlan(routes.first, routes.first, 'Direct route');
      if (!mounted) return;
      if (mode == 'Coverage' && host != null && !state.offlineMode) {
        final scan = AdaptiveCoverage(result.direct, result.chosen);
        final key = state.radioFilterKey;
        final next = await scan.scan(
            road: result.chosen,
            progress: 0,
            elapsed: 0,
            speed: 0,
            now: DateTime.now(),
            scope: (host, key),
            fetch: (x, y) => state.routeTile(host, x, y),
            current: () =>
                mounted &&
                !state.offlineMode &&
                state.coverageHostCode == host &&
                state.radioFilterKey == key,
            preview: true);
        if (!mounted) return;
        adaptive = scan;
        result = RoutePlan(result.direct, next ?? result.chosen,
            next == null ? '${result.reason}\n${scan.status}' : scan.status);
      }
      via = loop || result.chosen != result.direct;
      fromGps = origin.isEmpty;
      plan = result;
      projectedRoute = result.chosen;
      summary = '${a.$2} → ${b.$2}\n${result.reason}';
    } on FormatException catch (e) {
      summary = e.message;
    } catch (_) {
      summary = 'Route unavailable. Check your connection and try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> openMaps(Uri url) async {
    try {
      if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
    } catch (_) {}
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not open Google Maps.')));
    }
  }

  String stats(RoadRoute route) =>
      '${(route.metres / 1000).toStringAsFixed(1)} km · ${(route.seconds / 60).ceil()} min';

  @override
  Widget build(BuildContext context) {
    final route = projectedRoute;
    return Scaffold(
        appBar: AppBar(title: const Text('Plan a wardrive')),
        body: ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              'Plan while parked. Enter a place with its suburb or latitude, longitude.'),
          TextField(
              enabled: !busy,
              decoration: const InputDecoration(
                  labelText: 'From', hintText: 'Current location'),
              onChanged: (v) => setState(() {
                    origin = v.trim();
                    reset();
                  })),
          const SizedBox(height: 16),
          SegmentedButton<String>(
              showSelectedIcon: false,
              segments: [
                for (final m in ['Fastest', 'Coverage', 'Explore'])
                  ButtonSegment(value: m, label: Text(m))
              ],
              selected: {mode},
              onSelectionChanged: busy
                  ? null
                  : (v) => setState(() {
                        mode = v.single;
                        reset();
                      })),
          if (loop) ...[
            Text('Return to start · up to ${budget.round()} km'),
            Slider(
                value: budget,
                min: 5,
                max: 30,
                divisions: 5,
                onChanged: busy
                    ? null
                    : (v) => setState(() {
                          budget = v;
                          reset();
                        })),
            const Text(
                'Compare nearby loops for unchecked cells. Review the route before starting.'),
          ] else ...[
            TextFormField(
                initialValue: destination,
                enabled: !busy,
                decoration: const InputDecoration(labelText: 'Destination'),
                onChanged: (v) => setState(() {
                      destination = v.trim();
                      reset();
                    })),
            if (mode == 'Coverage')
              const Text(
                  'Prefer unchecked cells within 10% or 5 km extra, whichever is less. At most 10 extra minutes and 1.5 km from the direct route.'),
          ],
          const Text(
              'Preview uses Android place search and sends route coordinates, including potential detours and loop waypoints, to the public OSRM demo. Coverage checks use MeshMapper’s current region. Online even in offline recording mode.'),
          FilledButton(
              onPressed:
                  busy || (!loop && destination.isEmpty) ? null : calculate,
              child: Text(busy ? 'Checking routes…' : 'Preview on head unit')),
          if (summary.isNotEmpty)
            Text(summary)
          else if (plan != null && route != null)
            Text(plan!.reason),
          if (route != null) ...[
            if (!loop && plan != null && plan!.direct != plan!.chosen)
              Text('Direct · ${stats(plan!.direct)}'),
            Text('Preview · ${stats(route)}',
                style: Theme.of(context).textTheme.titleMedium),
            if (activeGuide == null) ...[
              if (mode == 'Coverage' && adaptive != null)
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: liveCoverage,
                    onChanged: (v) => setState(() => liveCoverage = v),
                    title: const Text('Adapt coverage while driving'),
                    subtitle: const Text(
                        'Look ahead 1, 2 or 3 km based on speed. Send nearby route points and destination to OSRM for possible detours, at most once a minute. Disabled offline.')),
              if (!loop)
                SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: reroute,
                    onChanged: (v) => setState(() => reroute = v),
                    title: const Text('Recalculate off route'),
                    subtitle: const Text(
                        'Sends new GPS coordinates and destination to OSRM. Returns to direct routing. Disabled during offline recording.')),
              FilledButton.icon(
                  icon: const Icon(Icons.navigation),
                  label: const Text('Start head unit guidance'),
                  onPressed: () => setState(() => activeGuide = DriveGuide(
                      route,
                      reroute: !loop && reroute,
                      adaptive: mode == 'Coverage' && liveCoverage
                          ? adaptive
                          : null))),
            ] else
              FilledButton(
                  onPressed: () => setState(reset),
                  child: const Text('End guidance')),
            if (!loop)
              const Text(
                  'Google Maps recalculates directions and may change the route. Check distance and stops before starting.'),
            if (!loop)
              OutlinedButton(
                  onPressed: () =>
                      openMaps(route.mapsUrl(via: via, fromGps: fromGps)),
                  child: const Text('Review directions in Google Maps')),
            if (activeGuide == null)
              TextButton(
                  onPressed: () => setState(reset),
                  child: const Text('Clear preview')),
          ],
          if (!loop && destination.isNotEmpty && !busy)
            TextButton(
                onPressed: () =>
                    openMaps(Uri.https('www.google.com', '/maps/dir/', {
                      'api': '1',
                      'travelmode': 'driving',
                      'destination': destination,
                      if (origin.isNotEmpty) 'origin': origin
                    })),
                child: const Text('Direct directions in Google Maps')),
          const Text('Routing © OpenStreetMap contributors · OSRM'),
        ]));
  }
}
