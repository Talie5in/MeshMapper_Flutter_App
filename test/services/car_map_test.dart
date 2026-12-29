import 'package:shared_preferences/shared_preferences.dart';
import 'dart:io';
import 'package:mesh_mapper/services/map_coverage.dart';
import 'package:mesh_mapper/utils/build_flavor.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:mesh_mapper/models/ping_data.dart';
import 'package:mesh_mapper/models/user_preferences.dart';
import 'package:mesh_mapper/utils/map_heading.dart';
import 'package:mesh_mapper/utils/ping_colors.dart';
import 'package:mesh_mapper/models/log_entry.dart';
import 'package:mesh_mapper/models/repeater.dart';
import 'package:mesh_mapper/providers/app_state_provider.dart';
import 'package:mesh_mapper/services/car_map.dart';
import 'package:mesh_mapper/services/car_preferences.dart';
import 'package:mesh_mapper/services/wardrive_route.dart';
import 'package:mesh_mapper/services/external_commands/external_command_models.dart';

class _Drive implements AppStateProvider {
  @override
  UserPreferences preferences = const UserPreferences();
  @override
  double? mapHeading;
  @override
  String? get wardriveId => wardriveStartedAt == null ? null : 'test';
  @override
  String get carMode => 'idle';
  @override
  DateTime? wardriveStartedAt = DateTime.utc(2026);
  @override
  bool isConnected = true;
  @override
  bool hasGpsLock = true;
  @override
  Position? get carPosition => currentPosition;
  @override
  Position? currentPosition = Position(
    latitude: -34.9,
    longitude: 138.6,
    timestamp: DateTime.utc(2026),
    accuracy: 5,
    altitude: 0,
    altitudeAccuracy: 0,
    heading: 0,
    headingAccuracy: 0,
    speed: 0,
    speedAccuracy: 0,
  );
  @override
  List<TxPing> txPings = [
    for (final year in [2025, 2026])
      TxPing(
        latitude: -34.9,
        longitude: 138.6,
        power: 1,
        timestamp: DateTime.utc(year),
        deviceId: 'private',
      ),
  ];
  @override
  List<RxPing> rxPings = [];
  @override
  List<DiscLogEntry> discLogEntries = [];
  @override
  List<TraceLogEntry> traceLogEntries = [];
  @override
  List<Repeater> repeaters = [
    for (final status in [0, 1, 3])
      Repeater(
        id: 'ab',
        hexId: 'private',
        name: 'Hill',
        lat: -35,
        lon: 138.61,
        lastHeard: 1,
        enabled: status,
      ),
  ];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Controls extends _Drive {
  final calls = <ExternalSessionCommand>[];
  @override
  ExternalCommandAdmission admitExternalSessionCommand(
          ExternalSessionCommand command) =>
      const ExternalCommandAdmission(
          disposition: ExternalCommandDisposition.admitted);

  @override
  Future<ExternalCommandCompletion> executeExternalSessionCommand(
      ExternalSessionCommand command,
      ExternalCommandAdmission admission) async {
    calls.add(command);
    return const ExternalCommandCompletion(
        success: true, disposition: ExternalCommandDisposition.admitted);
  }

  @override
  String get carMode => 'hybrid';
}

class _GridDrive extends _Drive {
  @override
  Map<String, String>? get radioFilterQuery => null;

  @override
  bool vectorOverlayActive = true;
  @override
  get coverageOverlayContext =>
      (host: 'sea', gridSize: 300, radioKey: null, recentDays: null);
  @override
  int get coveragePatchVersion => 0;
  @override
  Map<int, Never> get coveragePatchCells => const {};
  @override
  MapCoverage get mapCoverage => _coverage;
  final _coverage = MapCoverage((_, tile) async => tile.z == 10
      ? File('test/fixtures/coverage_cf2_z10_sea_164_357_gsize300.mvt')
          .readAsBytesSync()
      : null);
}

void main() {
  test('planner tap checks fresh stopped GPS and guidance again', () async {
    final drive = _Drive();
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    int opened = 0;
    bindCarMap(() => drive, openPlanner: () {
      opened++;
      return true;
    });
    addTearDown(() {
      activeGuide = null;
      unbindCarMap();
    });
    Future<bool> tap(double speed, {int age = 0, double accuracy = 1}) async {
      drive.currentPosition = Position(
          latitude: 0,
          longitude: 0,
          timestamp: DateTime.now().subtract(Duration(seconds: age)),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: speed,
          speedAccuracy: accuracy);
      const codec = StandardMethodCodec();
      late bool accepted;
      await messenger.handlePlatformMessage(
          'meshmapper/car',
          codec.encodeMethodCall(const MethodCall('planWardrive')),
          (reply) => accepted = codec.decodeEnvelope(reply!) as bool);
      return accepted;
    }

    expect(await tap(0), isTrue);
    expect(await tap(.02, accuracy: .12), isTrue);
    expect(await tap(.02, accuracy: .01), isFalse);
    expect(await tap(.1), isFalse);
    expect(await tap(10), isFalse);
    expect(await tap(-1), isFalse);
    expect(await tap(0, age: 6), isFalse);
    expect(await tap(0, accuracy: 0), isFalse);
    drive.hasGpsLock = false;
    expect(await tap(0), isFalse);
    drive.hasGpsLock = true;
    activeGuide = DriveGuide(RoadRoute(20, 5, []));
    expect(await tap(0), isFalse);
    expect(opened, 2);
  });

  test('car snapshots follow the phone style with independent opacity',
      () async {
    final messenger =
        TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    SharedPreferences.setMockInitialValues(
        {carStyleKey: 'phone', carOpacityKey: .45});
    final drive = _GridDrive();
    drive.preferences = drive.preferences
        .copyWith(mapStyle: 'light', coverageOverlayOpacity: .95);
    bindCarMap(() => drive);
    addTearDown(unbindCarMap);
    Future<Map> snapshot() async {
      const codec = StandardMethodCodec();
      late Map frame;
      await messenger.handlePlatformMessage(
          'meshmapper/car',
          codec
              .encodeMethodCall(const MethodCall('snapshot', [14.5, 800, 400])),
          (reply) => frame = codec.decodeEnvelope(reply!) as Map);
      return frame;
    }

    final frame = await snapshot();
    expect(frame['mapStyle'], 'day');
    drive.preferences = drive.preferences.copyWith(mapStyle: 'dark');
    expect((await snapshot())['mapStyle'], 'night');
    if (!personalClientBuild) expect(frame['nativeCoverage'][2], .45);
    drive.preferences = drive.preferences.copyWith(mapStyle: 'satellite');
    expect((await snapshot())['mapStyle'], 'satellite');
    expect(drive.preferences.coverageOverlayOpacity, .95);
  });

  if (personalClientBuild) {
    test(
        'coverage remains visible during a tile change and clears when disabled',
        () async {
      final messenger =
          TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
      SharedPreferences.setMockInitialValues({});
      final drive = _GridDrive();
      bindCarMap(() => drive);
      addTearDown(unbindCarMap);
      Future<List> grid(int zoom) async {
        const codec = StandardMethodCodec();
        late List rows;
        await messenger.handlePlatformMessage(
            'meshmapper/car',
            codec.encodeMethodCall(MethodCall('snapshot', [zoom, 800, 400])),
            (reply) =>
                rows = (codec.decodeEnvelope(reply!) as Map)['grid'] as List);
        return rows;
      }

      await grid(10);
      await Future<void>.delayed(Duration.zero);
      final loaded = await grid(10);
      expect(loaded, isNotEmpty);
      expect((loaded.first[4] as int) >> 24, (.30 * 255).round());
      expect(await grid(11), loaded);
      drive.vectorOverlayActive = false;
      expect(await grid(11), isEmpty);
    });
  }
  test('dashboard speed uses fresh nonnegative GPS metres per second', () {
    final drive = _Drive();
    Map<String, Object> frame(double speed, int age) {
      drive.currentPosition = Position(
          latitude: 0,
          longitude: 0,
          timestamp: DateTime.now().subtract(Duration(seconds: age)),
          accuracy: 5,
          altitude: 0,
          altitudeAccuracy: 0,
          heading: 0,
          headingAccuracy: 0,
          speed: speed,
          speedAccuracy: 1);
      return carSnapshot(drive)!;
    }

    expect(frame(0, 0)['kmh'], 0);
    expect(frame(25, 0)['kmh'], 90);
    expect(frame(20, 20)['kmh'], isNull);
    expect(frame(-1, 0)['kmh'], isNull);
    expect(frame(double.nan, 0)['kmh'], isNull);
  });

  test('phone compass controls the car bearing and defaults to north', () {
    final drive = _Drive()..mapHeading = 137.0;
    expect(carSnapshot(drive)!['bearing'], 0.0);
    expect(carSnapshot(drive)!['arrow'], 137.0);
    drive.preferences = drive.preferences.copyWith(mapAlwaysNorth: false);
    expect(carSnapshot(drive)!['bearing'], 137.0);
    expect(carSnapshot(drive)!['arrow'], 0.0);
    drive.mapHeading = null;
    expect(carSnapshot(drive)!['arrow'], 0.0);
    drive.preferences = drive.preferences.copyWith(mapAlwaysNorth: true);
    expect(carSnapshot(drive)!['arrow'], 0.0);
    expect(carSnapshot(drive)!['bearing'], 0.0);
  });

  test('GPS course holds at rest and falls back to meaningful motion', () {
    final course = MapHeading();
    Position fix(double lon, double speed, double direction) => Position(
        latitude: 0,
        longitude: lon,
        timestamp: DateTime.utc(2026),
        accuracy: 1,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: direction,
        headingAccuracy: 0,
        speed: speed,
        speedAccuracy: 0);
    course.update(fix(0, 10, 235));
    course.update(fix(0.00001, 0, 0));
    expect(course.degrees, 235);
    course.update(fix(0.0001, 0.5, -1));
    expect(course.degrees, closeTo(90, 0.01));
    course.reset();
    course.update(fix(0, 0, 0));
    expect(course.degrees, isNull);
  });

  test('car buttons use the phone command path and bind stop to its session',
      () async {
    final state = _Controls();
    for (final (action, mode) in [
      ('ping', ''),
      ('start', 'hybrid'),
      ('start', 'passive'),
      ('stop', 'hybrid')
    ]) {
      await carControl(state, {
        'operation': action,
        'mode': mode,
        'session': 'test',
        'issued': DateTime.now().millisecondsSinceEpoch
      });
    }
    expect(state.calls.map((c) => c.kind), [
      ExternalSessionCommandKind.manualPing,
      ExternalSessionCommandKind.startSession,
      ExternalSessionCommandKind.startSession,
      ExternalSessionCommandKind.stopSession
    ]);
    expect(
        state.calls.map((c) => c.mode), [null, 'hybrid', 'passive', 'hybrid']);
    expect(state.calls.last.sessionId, 'test');
  });
  test('stale stop cannot affect the next session', () async {
    expect(
        await carControl(_Drive(), {
          'issued': 1,
          'session': 'old',
          'operation': 'stop',
          'mode': 'hybrid'
        }),
        'Session changed');
  });
  test('only current drive observations and active repeater locations', () {
    final drive = _Drive();
    final data = carSnapshot(drive)!;
    expect(data['samples'], [
      [-34.9, 138.6, PingColors.txFail.toARGB32()],
    ]);
    expect(data['repeaters'], [
      [-35.0, 138.61, 'Hill'],
    ]);
    expect(data.toString(), isNot(contains('private')));
    drive.wardriveStartedAt = null;
    expect(carSnapshot(drive)!['samples'], isEmpty);
  });

  test('late echoes survive the Android channel codec without radio IDs', () {
    final drive = _Drive();
    drive.txPings.last.heardRepeaters.add(
      const HeardRepeater(repeaterId: 'secret'),
    );
    const codec = StandardMessageCodec();
    final wire =
        codec.decodeMessage(codec.encodeMessage(carSnapshot(drive))) as Map;
    expect(wire['samples'], [
      [-34.9, 138.6, PingColors.txSuccess.toARGB32()],
    ]);
    expect(wire.toString(), isNot(contains('secret')));
  });

  test('projected ping dots use the handset palette for every response type',
      () {
    final drive = _Drive();
    final time = drive.wardriveStartedAt!;
    drive.rxPings.add(RxPing(
        latitude: 1,
        longitude: 2,
        repeaterId: 'rx',
        timestamp: time,
        snr: 1,
        rssi: -50));
    for (final success in [true, false]) {
      drive.discLogEntries.add(DiscLogEntry(
          timestamp: time,
          latitude: 1,
          longitude: 2,
          discoveredNodes: [
            if (success)
              DiscoveredNodeEntry(
                  repeaterId: 'disc',
                  nodeType: 'REPEATER',
                  localSnr: 1,
                  localRssi: -50,
                  remoteSnr: 1)
          ]));
      drive.traceLogEntries.add(TraceLogEntry(
          timestamp: time,
          latitude: 1,
          longitude: 2,
          targetRepeaterId: 'trc',
          success: success));
    }
    drive.txPings.last.heardRepeaters
        .add(const HeardRepeater(repeaterId: 'multi', pathHops: ['hop']));
    const codec = StandardMessageCodec();
    final frame =
        codec.decodeMessage(codec.encodeMessage(carSnapshot(drive))) as Map;
    expect(
        (frame['samples'] as List).map((row) => row[2]),
        [
          PingColors.rx,
          PingColors.discSuccess,
          PingColors.discFail,
          PingColors.traceSuccess,
          PingColors.noResponse,
          PingColors.rx
        ].map((color) => color.toARGB32()));
  });

  test('no stale location while disconnected or waiting for GPS', () {
    final drive = _Drive()..hasGpsLock = false;
    expect(carSnapshot(drive), {'waiting': true});
    drive.isConnected = false;
    expect(carSnapshot(drive), isNull);
  });
}
