import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mesh_mapper/screens/route_planner.dart';
import 'package:mesh_mapper/services/wardrive_route.dart';

void main() {
  testWidgets('head unit opens one phone planner and keeps a draft',
      (tester) async {
    final key = GlobalKey<NavigatorState>();
    await tester
        .pumpWidget(MaterialApp(navigatorKey: key, home: const Scaffold()));
    expect(RoutePlanner.showOnPhone(key.currentState), true);
    await tester.pumpAndSettle();
    expect(RoutePlanner.isOpen, true);
    await tester.enterText(find.byType(TextField).first, 'Sample start');
    expect(RoutePlanner.showOnPhone(key.currentState), true);
    await tester.pumpAndSettle();
    expect(find.text('Sample start'), findsOneWidget);
    key.currentState!.pop();
    await tester.pumpAndSettle();
    expect(RoutePlanner.isOpen, false);
  });

  testWidgets(
      'a parked user can switch between point routing and a budgeted loop',
      (tester) async {
    tester.view.physicalSize = const Size(360, 780);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(const MaterialApp(home: RoutePlanner()));
    expect(find.text('Destination'), findsOneWidget);
    await tester.tap(find.text('Explore'));
    await tester.pumpAndSettle();
    expect(find.text('Destination'), findsNothing);
    expect(find.text('Return to start · up to 10 km'), findsOneWidget);
    await tester.tap(find.text('Fastest'));
    await tester.pumpAndSettle();
    expect(find.text('Destination'), findsOneWidget);
    expect(find.byType(Slider), findsNothing);
  });
  testWidgets(
      'guidance requires a separate start and can be ended from the phone',
      (tester) async {
    projectedRoute =
        RoadRoute(1200, 150, [(lat: 0.0, lon: 0.0), (lat: 0.0, lon: .01)]);
    addTearDown(() {
      activeGuide = null;
      projectedRoute = null;
    });
    await tester.pumpWidget(const MaterialApp(home: RoutePlanner()));
    expect(activeGuide, isNull);
    await tester.ensureVisible(find.text('Start head unit guidance'));
    await tester.tap(find.text('Start head unit guidance'));
    await tester.pumpAndSettle();
    expect(activeGuide?.reroute, false);
    await tester.ensureVisible(find.text('End guidance'));
    await tester.tap(find.text('End guidance'));
    await tester.pumpAndSettle();
    expect(activeGuide, isNull);
    expect(projectedRoute, isNull);
  });
}
