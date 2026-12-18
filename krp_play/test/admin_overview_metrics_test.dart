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
}
