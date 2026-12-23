import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/facility_info_screen.dart';
import 'package:krp_play/services/logout_cleanup.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('a student can log out even with another page underneath', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    await tester.runAsync(
      () => Supabase.initialize(
        url: 'http://127.0.0.1:9',
        publishableKey: 'test',
      ),
    );
    var loggedOut = false;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(navigatorKey: navigator, home: const Text('underneath')),
    );
    navigator.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => FacilityInfoScreen(
          category: 'krp',
          email: 'a@example.com',
          studentName: 'Ali',
          onLogout: () => loggedOut = true,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    // Menu > Make a report opens the report form on the Reports page.
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('ADMIN CONSOLE'), findsNothing);
    expect(find.text('Facing a problem?'), findsOneWidget);
    await tester.tap(find.text('Make a report'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100)); // scroll to it
    }
    expect(find.text('Create a report'), findsOneWidget);
    expect(find.text('Create a report').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pump();
    expect(find.text('Create a report'), findsNothing);
    expect(find.text('Create Report'), findsOneWidget); // the Reports page

    await tester.tap(find.byIcon(Icons.menu));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Log out'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(loggedOut, isTrue);

    // The same button at the bottom of the Profile page.
    loggedOut = false;
    await tester.tap(find.text('Profile'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.dragUntilVisible(
      find.text('Log out'),
      find.byKey(const ValueKey('student-profile')),
      const Offset(0, -200),
    );
    await tester.pump();
    await tester.tap(find.text('Log out'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 4));
    expect(loggedOut, isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('logging out does not wait for stuck notifications', (
    tester,
  ) async {
    var done = 0;
    cleanUpBeforeLogout(() => Completer<void>().future).then((_) => done++);
    cleanUpBeforeLogout(() async => throw StateError('x')).then((_) => done++);
    await tester.pump(const Duration(seconds: 4));
    expect(done, 2);
  });
}
