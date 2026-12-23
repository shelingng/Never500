// SCRUM-32: cancellation and refund policy.
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/booking_order.dart';
import 'package:krp_play/models/refund_policy.dart';
import 'package:krp_play/screens/admin/refund_record_dialog.dart';
import 'package:krp_play/services/booking_service.dart';
import 'package:krp_play/services/refund_proof.dart';
import 'package:krp_play/widgets/booking_history.dart';
import 'package:krp_play/widgets/pull_to_refresh.dart';
import 'package:krp_play/widgets/refund_card.dart';
import 'package:krp_play/widgets/student_refund_list.dart';

class HistoryFake extends BookingService {
  HistoryFake(this.order);
  final BookingOrder order;

  @override
  Future<List<BookingOrder>> getMyOrders() async => [order];
}

void main() {
  test('refunding one session keeps the rest of the booking', () {
    bool full(List<String> sessions, [List<String> refunds = const []]) =>
        isBookingFullyRefunded(
          sessionStatuses: sessions,
          otherRefundStatuses: refunds,
        );
    expect(full(['refunded', 'confirmed']), isFalse);
    expect(
      full(['refunded', 'cancelled_by_management'], ['awaiting_action']),
      isFalse,
    );
    expect(full(['refunded', 'refunded'], ['refunded']), isTrue);
    expect(full([]), isTrue); // older booking without sessions
  });

  test('bookings name the HitPay method the student used', () {
    OrderPayment pay(String? m) => OrderPayment(
      status: 'paid',
      gateway: 'hitpay',
      hitpayMethod: m,
      amount: 5,
    );
    expect(
      pay('touch_n_go').methodLabel,
      "Touch 'n Go eWallet (HitPay sandbox)",
    );
    expect(pay('shopee_pay').methodLabel, 'ShopeePay (HitPay sandbox)');
    expect(pay(null).methodLabel, 'HitPay sandbox');
    expect(paymentMethodName('awaiting_method'), isNull);
  });

  test('long refund references are shortened', () {
    expect(
      shortRefundReference('RF-SESSION-fbbacf77-d424-49c9-842a-0123456789ab'),
      'RF-FBBACF77',
    );
    expect(shortRefundReference('RF-LATE-1A2B3C4D'), 'RF-LATE-1A2B3C4D');
  });

  testWidgets('the refund card fits a phone and follows the status', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Widget card(String status, {bool admin = true, String remark = ''}) =>
        RefundCard(
          reference: 'RF-SESSION-fbbacf77-d424-49c9-842a-0123456789ab',
          amount: 9,
          status: status,
          facility: 'Badminton Court 02',
          session: '16 Dec 2026 · 9:00 PM',
          reason: 'Facility closed by KRP Management: Maintenance',
          remark: remark,
          proofPath: '1/proof.jpg',
          createdAt: DateTime.utc(2026, 12, 16, 6),
          completedAt: DateTime.utc(2026, 12, 17, 6),
          student: admin ? 'A Student With A Long Name · A24CS0000' : null,
          onRecord: admin ? () {} : null,
          onFailed: admin ? () {} : null,
        );
    Future<void> show(Widget child) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: SingleChildScrollView(child: child)),
      ),
    );

    await show(card('awaiting_action'));
    expect(tester.takeException(), isNull);
    expect(find.text('To refund'), findsOneWidget);
    expect(find.text('RF-FBBACF77'), findsOneWidget);
    expect(find.textContaining('23 Dec 2026'), findsOneWidget);
    expect(find.text('Record refund'), findsOneWidget);
    expect(find.text('View photo'), findsNothing);

    await show(card('refunded', remark: 'Cash - Receipt 102'));
    expect(find.text('Cash - Receipt 102'), findsOneWidget);
    expect(find.text('View photo'), findsOneWidget);
    expect(find.text('Paid back 17 Dec 2026, 2:00 PM'), findsOneWidget);
    expect(find.text('Record refund'), findsNothing);

    await show(card('awaiting_action', admin: false));
    expect(find.text('Contact KRP'), findsOneWidget);
    expect(find.text('Record refund'), findsNothing);
  });

  test('a proof must be a JPG or PNG up to 5 MB', () {
    ProofPhoto file(List<int> bytes) =>
        ProofPhoto(name: 'a.jpg', bytes: Uint8List.fromList(bytes));
    expect(file([0xFF, 0xD8, 0xFF, 0]).problem, isNull);
    expect(file([1, 2, 3, 4]).problem, contains('JPG or PNG'));
    expect(
      file([0xFF, 0xD8, ...List.filled(5 * 1024 * 1024, 0)]).problem,
      contains('5 MB'),
    );
  });

  testWidgets('a refund needs a method and a photo; a failed save keeps both', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final saved = <String>[];
    Object? failure = StateError('offline');
    bool? closed;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => closed = await showDialog<bool>(
              context: context,
              builder: (_) => RefundRecordDialog(
                refundReference: 'RF-1',
                amount: 'RM 9.00',
                pickPhoto: () async => ProofPhoto(
                  name: 'cash.png',
                  bytes: base64Decode(
                    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
                  ),
                ),
                onSave: (remark, photo) async {
                  if (failure != null) throw failure;
                  saved.add('$remark|${photo.name}');
                },
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> press(String text) async {
      await tester.tap(find.text(text));
      await tester.pumpAndSettle();
    }

    await press('open');
    await press('Save as refunded');
    expect(find.textContaining('Choose how the money'), findsOneWidget);
    await press('Cash');
    await press('Save as refunded');
    expect(find.text('Add a photo as proof.'), findsOneWidget);
    await press('Add photo');
    await press('Save as refunded');
    expect(find.textContaining('was not saved'), findsOneWidget);
    expect(find.text('Change photo'), findsOneWidget);
    failure = null;
    await press('Save as refunded');
    expect(saved, ['Cash|cash.png']);
    expect(closed, isTrue);
  });

  testWidgets('the booking card shows its refund', (tester) async {
    final order = BookingOrder.fromRow({
      'id': 'b1',
      'booking_reference': 'KRP-1',
      'status': 'confirmed',
      'total_amount': 18,
      'booking_items': [
        for (final s in ['confirmed', 'cancelled_by_management'])
          {
            'price': 9,
            'status': s,
            'time_slots': {
              'slot_date': '2099-01-01',
              'start_time': s == 'confirmed' ? '09:00:00' : '10:00:00',
              'end_time': s == 'confirmed' ? '10:00:00' : '11:00:00',
              'facilities': {'name': 'Court 1'},
            },
          },
      ],
      'payments': const [],
      'refunds': [
        {
          'amount': 9,
          'status': 'awaiting_action',
          'reason': 'Facility closed by KRP Management: Maintenance',
          'created_at': '2098-12-01T20:00:00Z',
        },
      ],
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: BookingHistoryView(service: HistoryFake(order)),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('You will get RM9.00 back'), findsOneWidget);
    expect(find.text('KRP closed this session: Maintenance.'), findsOneWidget);
    // 4 AM on 2 Dec in Malaysia, plus 7 days.
    expect(find.textContaining('by 9 Dec 2098'), findsOneWidget);
    expect(find.textContaining('Please contact KRP now.'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('ended bookings do not all look the same', (tester) async {
    final colours = <Color?>{};
    for (final (status, label) in [
      ('refunded', 'Refunded'),
      ('expired', 'Expired - not paid'),
      ('cancelled_by_management', 'Cancelled by management'),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BookingHistoryView(
                key: ValueKey(status),
                service: HistoryFake(
                  BookingOrder.fromRow({
                    'id': status,
                    'booking_reference': 'KRP-1',
                    'status': status,
                    'total_amount': 6,
                  }),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      colours.add(tester.widget<Text>(find.text(label)).style?.color);
    }
    expect(colours, hasLength(3));
    expect(find.byIcon(Icons.refresh), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('pulling down with a mouse reloads', (tester) async {
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: PullToRefresh(
          onRefresh: () async => loads++,
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            children: const [SizedBox(height: 50, child: Text('row'))],
          ),
        ),
      ),
    );
    await tester.drag(
      find.text('row'),
      const Offset(0, 400),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    expect(loads, 1);
  });

  testWidgets('a failed payback tells the student the money is still owed', (
    tester,
  ) async {
    String date(DateTime d) => '${d.day}/${d.month}';
    final now = DateTime.utc(2026, 12, 16);
    const failed = OrderRefund(amount: 6, status: 'failed');
    expect(failed.title, 'Refund RM6.00: delayed');
    expect(
      failed.nextStep(now, date),
      'Please contact the KRP admin to get your money back. $krpContact',
    );
    final late = OrderRefund(
      amount: 6,
      status: 'awaiting_action',
      createdAt: DateTime.utc(2026, 12, 1),
    );
    expect(
      late.nextStep(now, date),
      'This was due by 8/12. Please contact KRP.',
    );
    final paid = OrderRefund(amount: 6, status: 'refunded', completedAt: now);
    expect(paid.title, 'RM6.00 paid back');
    expect(paid.nextStep(now, date), contains('on 16/12'));
    Future<void> show(String? student) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RefundCard(
              reference: 'RF-1',
              amount: 6,
              status: student == null ? 'failed' : 'awaiting_action',
              facility: 'Badminton Court 1',
              session: '9:00 PM',
              student: student,
              onRecord: student == null ? null : () {},
              onFailed: student == null ? null : () {},
            ),
          ),
        ),
      ),
    );
    await show(null);
    expect(find.text('Refund delayed'), findsOneWidget);
    await show('Ali');
    expect(find.text('Payment failed, try again later'), findsOneWidget);
  });

  testWidgets('the refund page separates unpaid and refunded', (tester) async {
    tester.view.physicalSize = const Size(360, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> show(List<String> statuses) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StudentRefundList(
              key: ValueKey(statuses.join()),
              refunds: [
                for (final s in statuses)
                  RefundCard(
                    reference: 'RF-$s',
                    amount: 6,
                    status: s,
                    facility: 'Court $s',
                    session: '9:00 PM',
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    Finder card(String s) => find.textContaining('Court $s');

    await show(['refunded', 'awaiting_action', 'failed']);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(card('awaiting_action'), findsOneWidget);
    expect(card('failed'), findsOneWidget);
    double top(String s) => tester.getTopLeft(card(s)).dy;
    expect(top('awaiting_action'), lessThan(top('refunded')));
    expect(top('failed'), lessThan(top('refunded')));

    await tester.tap(find.text('Refunded').first);
    await tester.pumpAndSettle();
    expect(card('refunded'), findsOneWidget);
    expect(card('failed'), findsNothing);

    await show(['refunded']);
    expect(card('refunded'), findsOneWidget);
    await tester.tap(find.text('Not refunded'));
    await tester.pumpAndSettle();
    expect(find.textContaining('No refunds waiting'), findsOneWidget);

    // A "Refund completed" notification opens straight on Refunded.
    await tester.pumpWidget(const SizedBox());
    StudentRefundList.requestedFilter.value = true;
    await show(['refunded', 'failed', 'x']);
    expect(card('refunded'), findsOneWidget);
    expect(card('failed'), findsNothing);
    expect(StudentRefundList.requestedFilter.value, isNull);

    // Same when the list is already open.
    StudentRefundList.requestedFilter.value = false;
    await tester.pump();
    expect(card('failed'), findsOneWidget);
    expect(card('refunded'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
