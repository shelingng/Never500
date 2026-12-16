// SCRUM-51: affected-booking preview before closing sessions.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/admin/closure_dialog.dart';
import 'package:krp_play/services/closure_service.dart';

ClosurePreview preview(List<String> students, {int holds = 0}) =>
    ClosurePreview.fromRow({
      'affected': [
        for (final s in students)
          {
            'item_id': 'i-$s',
            'booking_id': 'b-$s',
            'booking_reference': 'KRP-7aff2108-1111-4111-8111-111111111111',
            'student_name': s,
            'matric_number': 'A24',
            'start_time': '21:00:00',
            'refund_amount': 6,
          },
      ],
      'refund_total': 6 * students.length,
      'pending_holds': holds,
    });

class Fake {
  Fake(this.previews);
  final List<Object> previews; // a ClosurePreview or an error, in order
  Object? closeError;
  final closed = <String>[];
  int? result = -1;

  Future<ClosurePreview> load() async {
    final next = previews.length > 1 ? previews.removeAt(0) : previews.first;
    if (next is ClosurePreview) return next;
    throw next;
  }

  Future<int> close(String reason, ClosurePreview seen) async {
    final error = closeError;
    closeError = null;
    if (error != null) throw error;
    closed.add('$reason|${seen.affected.map((a) => a.itemId).join(',')}');
    return seen.affected.length;
  }
}

Future<void> open(WidgetTester tester, Fake fake) async {
  tester.view.physicalSize = const Size(360, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => fake.result = await showDialog<int>(
            context: context,
            builder: (_) => ClosureDialog(
              title: 'Badminton Court 02 · 17 Dec 2026',
              sessions: 1,
              reasons: const ['Maintenance', 'College event'],
              loadPreview: fake.load,
              onClose: fake.close,
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
  await press(tester, 'open');
}

Future<void> press(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> chooseReason(WidgetTester tester) async {
  await tester.tap(find.byType(DropdownButtonFormField<String>));
  await tester.pumpAndSettle();
  await press(tester, 'Maintenance');
}

void main() {
  testWidgets('shows who is affected and closes only after a reason', (
    tester,
  ) async {
    final fake = Fake([
      preview(['Ali', 'Mei']),
    ]);
    await open(tester, fake);
    expect(tester.takeException(), isNull);
    expect(find.text('2 bookings will be affected'), findsOneWidget);
    expect(find.text('Ali · A24'), findsOneWidget);
    expect(find.text('9:00 PM · KRP-7AFF2108'), findsNWidgets(2));
    expect(find.text('RM12.00'), findsOneWidget);

    await press(tester, 'Close and refund RM12.00');
    expect(fake.closed, isEmpty);
    await chooseReason(tester);
    await press(tester, 'Close and refund RM12.00');
    expect(fake.closed, ['Maintenance|i-Ali,i-Mei']);
    expect(fake.result, 2);
  });

  testWidgets('cancel closes nothing', (tester) async {
    final fake = Fake([
      preview(['Ali']),
    ]);
    await open(tester, fake);
    await press(tester, 'Cancel');
    expect(fake.closed, isEmpty);
    expect(fake.result, isNull);
  });

  testWidgets('a booking made meanwhile is shown before closing', (
    tester,
  ) async {
    final fake = Fake([
      preview([]),
      preview(['Mei']),
    ])..closeError = StateError('CLOSURE_PREVIEW_CHANGED');
    await open(tester, fake);
    expect(find.textContaining('No bookings are affected'), findsOneWidget);
    await chooseReason(tester);
    await press(tester, 'Close sessions');
    expect(fake.closed, isEmpty);
    expect(find.textContaining('Nothing was closed'), findsOneWidget);
    expect(find.text('Mei · A24'), findsOneWidget);
    await press(tester, 'Close and refund RM6.00');
    expect(fake.closed, ['Maintenance|i-Mei']);
  });

  testWidgets('a payment in progress blocks closing', (tester) async {
    final fake = Fake([preview([], holds: 1)]);
    await open(tester, fake);
    expect(find.textContaining('Someone is paying'), findsOneWidget);
    await chooseReason(tester);
    await press(tester, 'Close sessions');
    expect(fake.closed, isEmpty);
  });

  testWidgets('a failed preview can be tried again and never closes', (
    tester,
  ) async {
    final fake = Fake([
      StateError('offline'),
      preview(['Ali']),
    ]);
    await open(tester, fake);
    expect(find.textContaining('Something went wrong'), findsOneWidget);
    await press(tester, 'Close sessions');
    expect(fake.closed, isEmpty);
    await press(tester, 'Try again');
    expect(find.text('1 booking will be affected'), findsOneWidget);
  });
}
