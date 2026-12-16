import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/checkout_recovery.dart';
import 'package:krp_play/models/payment_result.dart';
import 'package:krp_play/screens/payment_result_screen.dart';
import 'package:krp_play/services/booking_service.dart';
import 'package:krp_play/services/payment_return_store.dart';
import 'package:krp_play/widgets/payment_receipt_banner.dart';

const bookingId = '19186a5f-47ce-46c7-8cfe-88b3d2f1a80f';

void main() {
  test('web checkout stays in the current tab', () {
    expect(BookingService.sandboxCheckoutWindowName(web: true), '_self');
    expect(BookingService.sandboxCheckoutWindowName(web: false), '_blank');
  });

  test('return URL booking id ignores HitPay status', () {
    expect(
      paymentReturnBookingId(
        Uri.parse(
          'https://krp.example.com/payment-result?bookingId=$bookingId&reference=abc&status=completed',
        ),
      ),
      bookingId,
    );
    expect(
      paymentReturnBookingId(
        Uri.parse('https://krp.example.com/?status=completed'),
      ),
      isNull,
    );
    expect(
      paymentReturnBookingId(
        Uri.parse(
          'https://krp.example.com/payment-result?bookingId=not-a-booking&status=completed',
        ),
      ),
      isNull,
    );
  });

  test('server outcome decides the screen, not a completed redirect', () {
    expect(
      classifyPaymentResult(
        bookingStatus: 'confirmed',
        outcome: 'confirmed',
        lastAttempt: 'completed',
      ),
      PaymentResultKind.success,
    );
    expect(
      classifyPaymentResult(
        bookingStatus: 'pending_payment',
        outcome: null,
        lastAttempt: 'pending',
      ),
      PaymentResultKind.pending,
    );
    expect(
      classifyPaymentResult(
        bookingStatus: 'pending_payment',
        outcome: 'failed',
        lastAttempt: 'failed',
      ),
      PaymentResultKind.failed,
    );
    expect(
      classifyPaymentResult(
        bookingStatus: 'pending_payment',
        outcome: 'canceled',
        lastAttempt: 'failed',
      ),
      PaymentResultKind.cancelled,
    );
    expect(
      classifyPaymentResult(
        bookingStatus: 'expired',
        outcome: 'refund_required',
        lastAttempt: 'completed',
      ),
      PaymentResultKind.refundDue,
    );
  });

  testWidgets('confirmed payment shows the receipt and not a false pending', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentResultScreen(
          bookingId: bookingId,
          bookingService: _Fake({
            'bookingStatus': 'confirmed',
            'outcome': 'confirmed',
            'lastAttempt': 'completed',
          }),
          pollInterval: Duration.zero,
          maxAutomaticChecks: 2,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('Payment Successful'), findsOneWidget);
    expect(find.text('KRP-RESULT'), findsOneWidget);
    expect(find.text('Badminton Court 1'), findsOneWidget);
    expect(find.textContaining('5:00 PM - 6:00 PM'), findsOneWidget);
    expect(find.text('RM6.00'), findsOneWidget);
    expect(find.text('View My Bookings'), findsOneWidget);
    expect(find.text('Back to Home'), findsOneWidget);
    expect(find.text('Payment not confirmed yet'), findsNothing);
  });

  testWidgets('failed and cancelled payments do not show success', (
    tester,
  ) async {
    Future<void> show(Map<String, dynamic> status, String title) async {
      await tester.pumpWidget(
        MaterialApp(
          home: PaymentResultScreen(
            key: ValueKey(title),
            bookingId: bookingId,
            bookingService: _Fake(status),
            pollInterval: Duration.zero,
            maxAutomaticChecks: 1,
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.text(title), findsOneWidget);
      expect(find.text('Back to facilities'), findsOneWidget);
      expect(find.text('Payment Successful'), findsNothing);
    }

    await show({
      'bookingStatus': 'pending_payment',
      'outcome': 'failed',
      'lastAttempt': 'failed',
    }, 'Payment not completed');
    await show({
      'bookingStatus': 'pending_payment',
      'outcome': 'canceled',
      'lastAttempt': 'failed',
    }, 'Payment cancelled');
    await show({
      'bookingStatus': 'expired',
      'outcome': 'refund_required',
      'lastAttempt': 'completed',
    }, 'Payment needs a refund');
  });

  testWidgets('pending payment stays unconfirmed and can be checked again', (
    tester,
  ) async {
    final fake = _Fake.queue([
      {
        'bookingStatus': 'pending_payment',
        'outcome': 'pending',
        'lastAttempt': 'pending',
      },
      {
        'bookingStatus': 'pending_payment',
        'outcome': 'pending',
        'lastAttempt': 'pending',
      },
      {
        'bookingStatus': 'confirmed',
        'outcome': 'confirmed',
        'lastAttempt': 'completed',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: PaymentResultScreen(
          bookingId: bookingId,
          bookingService: fake,
          pollInterval: Duration.zero,
          maxAutomaticChecks: 2,
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(Duration.zero);
    await tester.pump();
    expect(find.text('Payment not confirmed yet'), findsOneWidget);
    expect(find.text('Payment Successful'), findsNothing);
    expect(find.text('Check Payment Status'), findsOneWidget);

    await tester.tap(find.text('Check Payment Status'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Payment Successful'), findsOneWidget);
  });

  test('payment route keeps the booking id when HitPay adds status', () {
    final route = Uri.parse(
      '/payment-result?bookingId=$bookingId&reference=abc&status=completed',
    );
    expect(paymentReturnBookingId(route), bookingId);
    expect(paymentReturnBookingId(Uri.parse('/')), isNull);
    expect(
      paymentReturnBookingId(Uri.parse('/?status=completed')),
      isNull,
    );
  });

  testWidgets('home banner opens the receipt and hides once it is resolved', (
    tester,
  ) async {
    final store = PaymentReturnStore(persist: false);
    await store.remember(bookingId);
    final fake = _Fake.queue([
      {
        'bookingStatus': 'pending_payment',
        'outcome': 'pending',
        'lastAttempt': 'pending',
      },
      {
        'bookingStatus': 'confirmed',
        'outcome': 'confirmed',
        'lastAttempt': 'completed',
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PaymentReceiptBanner(bookingService: fake, store: store),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(
      find.text('Your payment has been completed. View your booking receipt.'),
      findsOneWidget,
    );
    expect(find.text('Payment Successful'), findsNothing);

    await tester.tap(find.text('View Payment Receipt'));
    await tester.pump();
    await tester.pump();
    expect(find.text('Payment Successful'), findsOneWidget);

    await tester.ensureVisible(find.text('Back to Home'));
    await tester.tap(find.text('Back to Home'));
    await tester.pumpAndSettle();
    expect(find.text('View Payment Receipt'), findsNothing);
    expect(await store.read(), isNull);
  });

  testWidgets('a cancelled payment does not leave the home receipt banner', (
    tester,
  ) async {
    final store = PaymentReturnStore(persist: false);
    await store.remember(bookingId);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PaymentReceiptBanner(
            bookingService: _Fake({
              'bookingStatus': 'pending_payment',
              'outcome': 'canceled',
              'lastAttempt': 'failed',
            }),
            store: store,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(find.text('View Payment Receipt'), findsNothing);
    expect(find.text('Payment Successful'), findsNothing);
    expect(await store.read(), isNull);
  });
}

class _Fake extends BookingService {
  _Fake(Map<String, dynamic> status) : statuses = [status];
  _Fake.queue(this.statuses);

  final List<Map<String, dynamic>> statuses;
  var calls = 0;

  @override
  Future<Map<String, dynamic>> getHitpayPaymentStatus(String bookingId) async {
    final index = calls >= statuses.length ? statuses.length - 1 : calls;
    calls++;
    return statuses[index];
  }

  @override
  Future<CheckoutRecovery?> getCheckoutForRecovery({String? bookingId}) async {
    return CheckoutRecovery.fromRow({
      'id': bookingId,
      'user_id': 'student',
      'booking_reference': 'KRP-RESULT',
      'status': 'confirmed',
      'total_amount': 6,
      'is_demo': false,
      'booking_items': [
        {
          'price': 6,
          'status': 'confirmed',
          'time_slots': {
            'slot_date': '2026-12-20',
            'start_time': '17:00:00',
            'end_time': '18:00:00',
            'facilities': {'name': 'Badminton Court 1'},
          },
        },
      ],
      'payments': [],
    });
  }
}
