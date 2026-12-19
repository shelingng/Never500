import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/admin/admin_inbox.dart';

void main() {
  test('reconnect emits every new unread alert once and ignores replay', () {
    final changes = InboxChanges();
    Alert alert(String id, {bool read = false}) =>
        {'id': id, 'source_id': 'order-$id', 'kind': 'booking', 'is_read': read};
    expect(changes.accept([alert('old')]), isEmpty);
    expect(changes.accept([]), isEmpty);
    final rows = [alert('b'), alert('a'), alert('a'), alert('old'), alert('c', read: true)];
    expect(changes.accept(rows).map((r) => r['source_id']),
        ['order-b', 'order-a']);
    expect(changes.accept(rows), isEmpty);
  });

  test('first live event after an empty baseline is visible', () {
    final changes = InboxChanges();
    changes.accept([]);
    expect(changes.accept([{'id': 'new', 'is_read': false}]), hasLength(1));
  });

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
