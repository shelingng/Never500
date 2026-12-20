import 'package:flutter_test/flutter_test.dart';
import '../lib/services/admin_overview_metrics.dart';

void main() {
  final now = DateTime.parse('2026-12-18T02:00:00Z');
  final paid = {
    'status': 'paid', 'amount': '6.50', 'currency': 'MYR',
    'paid_at': '2026-12-17T16:30:00Z', 'payment_gateway': 'hitpay',
    'hitpay_payment_request_id': 'request', 'transaction_reference': 'charge',
  };
  final booking = {
    'status': 'confirmed', 'total_amount': '6.50',
    'booking_date': '2026-12-18', 'payments': [paid, paid],
  };
  test('Malaysia date and period boundaries exclude future days', () {
    expect(overviewInPeriod('2026-12-17T16:00:00Z', now, 'Daily'), true);
    expect(overviewInPeriod('2026-12-19', now, 'Weekly'), false);
    expect(overviewInPeriod('2026-12-12', now, 'Weekly'), true);
    expect(overviewInPeriod('2026-12-11', now, 'Weekly'), false);
    expect(overviewInPeriod('2026-11-19', now, 'Monthly'), true);
    expect(overviewInPeriod('2026-11-18', now, 'Monthly'), false);
  });
  test('revenue uses verified payment date, preserves cents and deduplicates', () {
    final futureBooking = {...booking, 'booking_date': '2026-12-20'};
    expect(overviewMatches(futureBooking, 'bookings', 'Daily', now), false);
    expect(overviewMatches(futureBooking, 'revenue', 'Daily', now), true);
    expect(overviewRevenue([futureBooking]), 'RM 6.50');
  });
  test('never counts unpaid, simulated, mismatched or request-only payments', () {
    for (final payment in [
      {...paid, 'status': 'pending'},
      {...paid, 'status': 'simulated_success'},
      {...paid, 'amount': '5.00'},
      {...paid, 'transaction_reference': 'request'},
      {...paid, 'paid_at': null},
      {...paid, 'currency': 'USD'},
    ]) {
      expect(overviewRevenue([{...booking, 'payments': [payment]}]), 'RM 0.00');
    }
    expect(overviewRevenue([{...booking, 'is_demo': true}]), 'RM 0.00');
  });
  test('all unresolved reports count regardless of creation date', () {
    final result = overviewStats(bookings: [booking], reports: [
      {'status': 'submitted', 'created_at': '2026-01-01'},
      {'status': 'under_review'},
      {'status': 'Under Review'},
      {'status': 'resolved'},
    ], failedRefunds: 2, now: now);
    expect(result['Daily'], {
      'bookings': '1', 'revenue': 'RM 6.50', 'active': '1',
      'reports': '3', 'failed': '2',
    });
  });
  test('manual reservations remain active but unrecorded cash is not revenue', () {
    final manual = {...booking, 'payments': [], 'status': 'Paid'};
    expect(overviewActive(manual), true);
    expect(overviewRevenue([manual]), 'RM 0.00');
  });

  test('gross receipts preserve paid refunds and exclude pending attempts', () {
    final result = overviewStats(
      bookings: [
        {...booking, 'status': 'Refunded'},
        {...booking, 'status': 'pending_payment',
          'payments': [{...paid, 'status': 'pending'}]},
      ],
      reports: [],
      failedRefunds: 0,
      now: now,
    );
    expect(result['Daily']!['revenue'], 'RM 6.50');
    expect(result['Daily']!['active'], '0');
    expect(result['Daily']!['bookings'], '2');
  });

  test('payment and session dates remain independent across KL midnight', () {
    final row = {...booking, 'booking_date': '2026-12-22'};
    expect(overviewDateLabel(overviewPayment(row)?['paid_at']), '2026-12-18');
    expect(overviewBookingLabel(row), 'Booking date · 2026-12-22');
    expect(overviewDateLabel('2026-12-17T15:59:59Z'), '2026-12-17');
    expect(overviewDateLabel(null), 'Unavailable');
  });

  test('legacy booking uses cart date and never mislabels creation', () {
    final row = {
      'created_at': '2026-12-17T16:10:00Z',
      'checkout_payload': [{'booking_date': '2026-12-20'}],
    };
    expect(overviewBookingLabel(row), 'Booking date · 2026-12-20');
    expect(overviewMatches(row, 'bookings', 'Daily', now), isFalse);
    expect(overviewBookingLabel({'created_at': row['created_at']}),
        'Created · 2026-12-18');
  });

  test('legacy paid attempts without currency stay separate from MYR', () {
    final legacy = <String, dynamic>{
      ...paid, 'payment_gateway': 'billplz', 'currency': null,
    };
    final row = {
      ...booking, 'booking_reference': 'KRP-TEST',
      'payments': [legacy, {...legacy, 'currency': ' '},
        {...legacy, 'status': 'pending'}, {...legacy, 'currency': 'USD'}],
    };
    expect(overviewRevenue([row]), 'RM 0.00');
    final records = overviewMissingCurrency([row], 'Daily', now);
    expect(records, hasLength(2));
    expect(records.first.reference, 'KRP-TEST');
    expect(records.first.gateway, 'billplz');
    expect(records.first.date, '2026-12-18');
    expect(overviewMissingCurrency([{...row, 'is_demo': true}], 'Daily', now),
        isEmpty);
  });

  test('correcting a currency removes its warning and counts one payment', () {
    final row = {...booking, 'payments': [paid, {...paid, 'currency': ' myr '}]};
    expect(overviewRevenue([row]), 'RM 6.50');
    expect(overviewMissingCurrency([row], 'Daily', now), isEmpty);
  });

  test('closed placeholders cannot become receipts when currency is added', () {
    final row = {...booking, 'status': 'Closed (Maintenance)'};
    expect(overviewRevenue([row]), 'RM 0.00');
    expect(overviewMatches(row, 'revenue', 'Daily', now), isFalse);
  });

  test('missing currency counts follow the selected payment window', () {
    final row = {
      ...booking,
      'payments': [{...paid, 'currency': '', 'paid_at': '2026-12-11T16:00:00Z'}],
    };
    expect(overviewMissingCurrency([row], 'Daily', now), isEmpty);
    expect(overviewMissingCurrency([row], 'Weekly', now), hasLength(1));
    expect(overviewMissingCurrency([row], 'Monthly', now), hasLength(1));
  });

  test('cross-date orders count once in each matching period, not per slot', () {
    final row = {
      ...booking,
      'booking_date': '2026-12-17',
      'booking_items': [
        {'status': 'confirmed', 'time_slots': {'slot_date': '2026-12-17'}},
        {'status': 'confirmed', 'time_slots': {'slot_date': '2026-12-18'}},
        {'status': 'confirmed', 'time_slots': {'slot_date': '2026-12-18'}},
      ],
    };
    expect(overviewMatches(row, 'bookings', 'Daily', now), isTrue);
    expect(overviewMatches(row, 'active', 'Daily', now), isTrue);
    expect(overviewStats(bookings: [row], reports: [], failedRefunds: 0,
        now: now)['Weekly']!['bookings'], '1');
    expect(overviewBookingLabel(row), 'Booking dates · 2026-12-17, 2026-12-18');
  });

  test('cancelled session does not count as active in its date window', () {
    final row = {
      ...booking,
      'booking_items': [
        {'status': 'confirmed', 'time_slots': {'slot_date': '2026-12-17'}},
        {'status': 'cancelled_by_management',
          'time_slots': {'slot_date': '2026-12-18'}},
      ],
    };
    expect(overviewMatches(row, 'bookings', 'Daily', now), isTrue);
    expect(overviewMatches(row, 'active', 'Daily', now), isFalse);
    expect(overviewMatches(row, 'active', 'Weekly', now), isTrue);
    expect(overviewMatches(row, 'revenue', 'Daily', now), isTrue);
  });
}
