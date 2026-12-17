import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import '../lib/admin19_preview.dart' as preview;

void main() {
  testWidgets('Inbox opens, marks all, receives a new report and opens it', (tester) async {
    preview.main();
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications (2 unread)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.notifications_none));
    await tester.pumpAndSettle();
    expect(find.text('Booking confirmed'), findsOneWidget);
    expect(find.text('New student report'), findsOneWidget);
    await tester.tap(find.text('Mark all as read'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.close));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications (0 unread)'), findsOneWidget);
    await tester.tap(find.text('New report'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Notifications (1 unread)'), findsOneWidget);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(find.text('Example record DEMO-01'), findsOneWidget);
  });
}
