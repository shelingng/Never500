// SCRUM-58: the report timeline and the "not a refund" note.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/widgets/report_timeline.dart';

void main() {
  final replied = DateTime.utc(2026, 12, 20, 2, 30);

  test('a new report has only "Sent" done', () {
    final steps = reportTimelineSteps(status: 'Submitted', sentAt: '20 DEC 2026');
    expect([for (final s in steps) s.done], [true, false, false]);
    expect(steps.first.when, '20 DEC 2026');
    expect(steps.last.label, 'Closed');
  });

  test('under review shows when the admin answered', () {
    final steps = reportTimelineSteps(
      status: 'Under Review',
      sentAt: 'x',
      respondedAt: replied,
    );
    expect([for (final s in steps) s.done], [true, true, false]);
    expect(steps[1].when, isNotNull);
    expect(steps[2].when, isNull);
  });

  test('rejected is a final step with its time', () {
    final steps = reportTimelineSteps(
      status: 'Rejected',
      sentAt: 'x',
      respondedAt: replied,
    );
    expect(steps.last.label, 'Closed');
    expect(steps.last.done, isTrue);
    expect(steps.last.when, isNotNull);
  });

  testWidgets('a resolved report says it is not a payment or refund', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ReportTimeline(status: 'Resolved', sentAt: 'x', respondedAt: replied),
      ),
    ));
    expect(find.text(reportNotRefundNote), findsOneWidget);
    expect(find.text('Closed'), findsOneWidget);
  });

  testWidgets('a submitted report shows no refund note', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: ReportTimeline(status: 'Submitted', sentAt: 'x')),
    ));
    expect(find.text(reportNotRefundNote), findsNothing);
  });
}
