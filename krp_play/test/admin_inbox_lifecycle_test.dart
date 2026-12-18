import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/admin/admin_inbox.dart';

void main() {
  testWidgets('notification sheet can outlive owner without disposed listeners',
      (tester) async {
    final visible = ValueNotifier(true);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ValueListenableBuilder<bool>(
          valueListenable: visible,
          builder: (_, show, __) => show
              ? AdminInbox(preview: true, open: (_, __) {})
              : const Text('Owner removed'),
        ),
      ),
    ));
    await tester.tap(find.byIcon(Icons.notifications_none));
    await tester.pumpAndSettle();
    expect(find.text('Preview · Notifications'), findsOneWidget);

    // Simulate the parent replacing its screen while the overlay is open.
    visible.value = false;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Preview · Notifications'), findsNothing);
    expect(find.text('Owner removed'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    visible.dispose();
  });

  testWidgets('closing the sheet leaves the inbox reusable', (tester) async {
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: AdminInbox(preview: true, open: (_, __) {}),
    )));
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byIcon(Icons.notifications_none));
      await tester.pumpAndSettle();
      expect(find.text('Preview · Notifications'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
    await tester.pumpWidget(const SizedBox.shrink());
    expect(tester.takeException(), isNull);
  });
}
