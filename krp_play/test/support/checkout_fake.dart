import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:krp_play/models/booking.dart';
import 'package:krp_play/models/checkout_recovery.dart';
import 'package:krp_play/screens/facilities_screen.dart';
import 'package:krp_play/services/booking_service.dart';

class CheckoutFake extends BookingService {
  final keys = <String>[];
  Completer<Map<String, dynamic>>? pending;
  Object? error;
  bool availabilityFails = false;
  final occupied = <Booking>[];
  List<Booking> submitted = [];

  @override
  Future<List<Map<String, dynamic>>> getOperatingSchedules() async => [
    for (var day = 0; day < 7; day++)
      for (final window in [
        if (day == 0 || day == 6) ['10:00:00', '13:00:00'],
        if (day == 0 || day == 6)
          ['15:00:00', '19:00:00']
        else
          ['17:00:00', '19:00:00'],
        ['21:00:00', '23:00:00'],
      ])
        {
          'day_of_week': day,
          'start_time': window[0],
          'end_time': window[1],
          'slot_minutes': 60,
          'is_active': true,
        },
  ];

  @override
  Future<List<Map<String, dynamic>>> getFacilities() async => [
    {'name': 'Badminton Court 1', 'krp_price': 6, 'non_krp_price': 8},
    {'name': 'Badminton Court 2', 'krp_price': 6, 'non_krp_price': 8},
    {'name': 'Dart Board', 'krp_price': 3, 'non_krp_price': 5},
  ];

  @override
  Future<List<Booking>> getBookingsForDate(DateTime date) async {
    if (availabilityFails) throw StateError('offline');
    return occupied.where((b) => DateUtils.isSameDay(b.date, date)).toList();
  }

  @override
  Future<Map<String, dynamic>> reserveCart(
    List<Booking> cart, {
    required String requestId,
  }) async {
    keys.add(requestId);
    submitted = List<Booking>.from(cart);
    if (error is PostgrestException) {
      final item = cart.first;
      occupied.add(
        Booking(
          id: 'other-user-booking',
          userId: 'other-user',
          facilityName: item.facilityName,
          date: item.date,
          timeSlots: List<String>.from(item.timeSlots as List),
          pricePerSession: item.pricePerSession,
          totalPrice: item.totalPrice,
          status: 'confirmed',
        ),
      );
    }
    if (error != null) throw error!;
    return pending?.future ??
        Future.value({
          'id': 'test-order',
          'reference': 'KRP-test',
          'total_amount': cart.fold<num>(
            0,
            (sum, item) => sum + (item.totalPrice as num),
          ),
          'status': 'pending_payment',
          'payment_deadline': DateTime.now()
              .add(const Duration(minutes: 10))
              .toIso8601String(),
        });
  }

  bool confirmImmediately = false;

  @override
  Future<CheckoutRecovery?> getCheckoutForRecovery({String? bookingId}) async =>
      null;

  @override
  Future<Map<String, dynamic>> createHitpayPayment(String bookingId) async {
    if (confirmImmediately) {
      return {
        'paymentUrl': null,
        'paymentRequestId': 'sandbox-request',
        'bookingStatus': 'confirmed',
        'currency': 'MYR',
      };
    }
    return {
      'paymentUrl':
          'https://securecheckout.sandbox.hit-pay.com/payment-request/test/checkout',
      'paymentRequestId': 'sandbox-request',
      'bookingStatus': 'pending_payment',
      'currency': 'MYR',
    };
  }
}

Future<void> closeCheckout(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  // Disposing the facilities screen unsubscribes its realtime channel. The
  // test client waits, then schedules one more short disconnect timer.
  await tester.pump(const Duration(seconds: 51));
  await tester.pump(const Duration(seconds: 7));
}

Future<void> tapText(WidgetTester tester, String text) async {
  final finder = find.text(text).last;
  await tester.ensureVisible(finder);
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> openPayment(
  WidgetTester tester,
  CheckoutFake fake, {
  bool addDart = false,
}) async {
  tester.view.physicalSize = const Size(1200, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: FacilitiesScreen(
        category: 'krp',
        email: 'test@example.com',
        bookingService: fake,
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tapText(tester, 'Badminton');
  await tapText(tester, 'Add to cart');
  if (addDart) {
    await tapText(tester, 'Dart');
    await tapText(tester, 'Add to cart');
  }
  await tapText(tester, 'View order');
  await tapText(tester, addDart ? 'Checkout · RM9.00' : 'Checkout · RM6.00');
  expect(
    fake.keys,
    isEmpty,
    reason: 'Cart and method selection do not acquire a hold',
  );
}

void checkoutTestWidgets(String description, WidgetTesterCallback body) {
  testWidgets(description, (tester) async {
    try {
      await body(tester);
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
      await tester.pump(const Duration(seconds: 51));
      await tester.pump(const Duration(seconds: 7));
      await tester.pump();
    }
  });
}
