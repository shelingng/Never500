// SCRUM-91: refunds through the HitPay sandbox.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/refund_policy.dart';
import 'package:krp_play/screens/admin/hitpay_refund_dialog.dart';
import 'package:krp_play/services/hitpay_refund.dart';
import 'package:krp_play/widgets/refund_card.dart';

void main() {
  test('only bookings paid through HitPay can be refunded by HitPay', () {
    Map<String, dynamic> pay(String id, String gateway, {String s = 'paid'}) =>
        {
          'id': id,
          'booking_id': 'b1',
          'status': s,
          'payment_gateway': gateway,
          'hitpay_payment_request_id': gateway == 'hitpay' ? 'req' : null,
        };
    final refund = {'booking_id': 'b1', 'payment_id': 'p1'};
    bool ok(List<Map<String, dynamic>> payments) =>
        HitpayRefund.available(refund, payments);
    expect(ok([pay('p1', 'hitpay')]), isTrue);
    expect(ok([pay('p1', 'billplz')]), isFalse);
    expect(ok([pay('p1', 'prototype_demo', s: 'simulated_success')]), isFalse);
    expect(ok([pay('p1', 'hitpay', s: 'failed')]), isFalse);
    expect(
      ok([
        {...pay('p1', 'hitpay'), 'hitpay_payment_method': 'duitnow'},
      ]),
      isFalse,
    );
    // The refund points to an earlier failed try.
    expect(ok([pay('p1', 'hitpay', s: 'failed'), pay('p2', 'hitpay')]), isTrue);
    expect(ok([pay('p1', 'cash'), pay('p2', 'hitpay')]), isFalse);
    expect(ok([]), isFalse);
  });

  testWidgets('admin and student see the right thing in every situation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    Future<void> show(
      String status, {
      bool admin = true,
      bool hitpay = true,
      bool waiting = false,
      bool later = false,
      bool manual = false,
    }) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RefundCard(
              reference: 'RF-1',
              amount: 6,
              status: status,
              facility: 'Badminton Court 1',
              session: '9:00 PM',
              remark: status == 'refunded' ? 'Refunded through HitPay' : '',
              failureReason: 'HitPay could not send this refund.',
              adminNote: 'Insufficient balance',
              student: admin ? 'Ali' : null,
              onRecord: admin && manual ? () {} : null,
              onHitpay: admin && hitpay ? () {} : null,
              viaHitpay: hitpay,
              hitpayWaiting: waiting,
              hitpayLater: later,
              hitpayRefundId: 'rf-123',
            ),
          ),
        ),
      ),
    );
    void sees(List<String> yes, [List<String> no = const []]) {
      for (final t in yes) {
        expect(find.textContaining(t), findsWidgets, reason: t);
      }
      for (final t in no) {
        expect(find.textContaining(t), findsNothing, reason: t);
      }
      expect(tester.takeException(), isNull);
    }

    // 1. Closed, paid through HitPay.
    await show('awaiting_action');
    sees(['To refund', 'Refund with HitPay'], ['manual', 'Record']);
    await show('awaiting_action', admin: false);
    sees(['Refund coming', 'do not need to do'], ['ontact', 'HitPay']);
    // The payment is too new. The student is not told that it failed.
    await show('processing', later: true);
    sees(['To refund', 'too new', 'Refund with HitPay'], ['manual']);
    await show('processing', later: true, admin: false);
    sees(['Refund coming'], ['too new', 'ontact', 'delayed']);
    // 2. HitPay has not confirmed.
    await show('processing', waiting: true);
    sees(['Waiting for HitPay', 'Check again'], ['manual', 'Record']);
    await show('processing', waiting: true, admin: false);
    sees(['Refund being processed'], ['ontact']);
    // 3. Confirmed.
    await show('refunded');
    sees(['HitPay refund ID: rf-123'], ['Refund with HitPay', 'manual']);
    await show('refunded', admin: false);
    sees(['Refunded'], ['rf-123', 'ontact']);
    // 4. HitPay said no.
    await show('failed', manual: true);
    sees(['HitPay refund failed', 'Insufficient', 'Try HitPay again', 'Refund manually']);
    await show('failed', admin: false);
    sees(['Refund delayed', 'contact the KRP admin', '7-553 3333'], ['Insufficient', 'HitPay']);
    // 5. Not paid through HitPay.
    await show('awaiting_action', hitpay: false, manual: true);
    sees(['Record refund'], ['Refund with HitPay']);
    await show('awaiting_action', hitpay: false, admin: false);
    sees(['contact KRP to arrange'], ['original payment']);
  });

  test('the closing message says what happened to every refund', () {
    final result = AutoRefundResult()
      ..refunded = 2
      ..failed = 1
      ..manual = 1;
    expect(
      result.message,
      '2 refunded through HitPay. 1 could not be sent. '
      'Check Refund Management. 1 to refund by hand.',
    );
  });

  testWidgets('sending needs a confirm, blocks double taps and shows errors', (
    tester,
  ) async {
    var calls = 0;
    var answer = Completer<String>();
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await showDialog<String>(
              context: context,
              builder: (_) => HitpayRefundDialog(
                refundReference: 'RF-1',
                amount: 'RM 6.00',
                student: 'Ali',
                session: '9:00 PM',
                onSend: () {
                  calls++;
                  return answer.future;
                },
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(calls, 0);
    expect(find.text('RM 6.00'), findsOneWidget);

    await tester.tap(find.text('Send refund'));
    await tester.pump();
    await tester.tap(find.text('Sending...'));
    expect(calls, 1);
    answer.completeError(const HitpayRefundException('Balance too low'));
    await tester.pumpAndSettle();
    expect(find.text('Balance too low'), findsOneWidget);

    answer = Completer()..complete('refunded');
    await tester.tap(find.text('Send refund'));
    await tester.pumpAndSettle();
    expect([calls, result], [2, 'refunded']);
  });

  test('the student is not told to contact KRP while HitPay is sending', () {
    final refund = OrderRefund.fromRow({
      'amount': 6,
      'status': 'processing',
      'hitpay_sent_at': '2026-12-17T00:00:00Z',
    });
    expect(
      refund.nextStep(DateTime.utc(2026, 12, 17), (d) => '$d'),
      contains('do not need to do anything'),
    );
  });
}
