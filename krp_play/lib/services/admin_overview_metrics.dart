// Dashboard dates are calendar days in Malaysia, independent of browser timezone.
DateTime malaysiaDay(DateTime instant) {
  final local = instant.toUtc().add(const Duration(hours: 8));
  return DateTime.utc(local.year, local.month, local.day);
}

DateTime? _day(Object? value) {
  final text = value?.toString() ?? '';
  final parsed = DateTime.tryParse(text);
  if (parsed == null) return null;
  if (RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(text)) {
    return DateTime.utc(parsed.year, parsed.month, parsed.day);
  }
  return malaysiaDay(parsed);
}

String _status(Object? value) =>
    (value?.toString() ?? '').trim().toLowerCase().replaceAll('_', ' ');

int? _cents(Object? value) {
  final number = num.tryParse(value?.toString() ?? '');
  if (number == null || !number.isFinite || number < 0) return null;
  return (number * 100).round();
}

bool overviewInPeriod(Object? value, DateTime now, String period) {
  final date = _day(value);
  if (date == null) return false;
  final diff = malaysiaDay(now).difference(date).inDays;
  final days = period == 'Daily' ? 1 : period == 'Weekly' ? 7 : 30;
  return diff >= 0 && diff < days;
}

String overviewDateLabel(Object? value) {
  final day = _day(value);
  return day == null ? 'Unavailable' : day.toIso8601String().split('T').first;
}

Object? overviewSessionDate(Map row) {
  final payload = row['checkout_payload'];
  final first = payload is List && payload.isNotEmpty && payload.first is Map
      ? payload.first as Map
      : const {};
  return row['booking_date'] ?? first['booking_date'] ?? first['date'];
}

// A legacy row may only have its creation date. Never label it as a session.
Object? _bookingDate(Map row) => overviewSessionDate(row) ?? row['created_at'];

String overviewBookingLabel(Map row) {
  final session = overviewSessionDate(row);
  return session == null
      ? 'Created · ${overviewDateLabel(row['created_at'])}'
      : 'Booking date · ${overviewDateLabel(session)}';
}

// Each row represents a payment attempt, not a unique reservation. Amounts
// without an explicit currency are never added to the MYR total.
List<({String reference, String gateway, String date})> overviewMissingCurrency(
  Iterable<Map> bookings,
  String period,
  DateTime now,
) {
  final result = <({String reference, String gateway, String date})>[];
  for (final row in bookings) {
    final payments = row['payments'];
    if (row['is_demo'] == true || payments is! List) continue;
    for (final payment in payments.whereType<Map>()) {
      if (_status(payment['status']) != 'paid' ||
          (payment['currency'] ?? '').toString().trim().isNotEmpty ||
          !overviewInPeriod(payment['paid_at'], now, period)) continue;
      result.add((
        reference: (row['booking_reference'] ?? row['id'] ?? 'Unknown').toString(),
        gateway: (payment['payment_gateway'] ?? 'Unknown').toString(),
        date: overviewDateLabel(payment['paid_at']),
      ));
    }
  }
  result.sort((a, b) => b.date.compareTo(a.date));
  return result;
}

bool overviewActive(Map row) =>
    row['is_demo'] != true &&
    ['confirmed', 'paid', 'booked'].contains(_status(row['status']));

bool overviewBooking(Map row) =>
    row['is_demo'] != true && !_status(row['status']).startsWith('closed');

// Only a persisted, matching paid payment contributes to gross revenue.
// Count a booking at most once, even when it has multiple payment attempts.
Map? overviewPayment(Map row) {
  if (!overviewBooking(row)) return null;
  final total = _cents(row['total_amount']);
  final payments = row['payments'];
  if (total == null || total <= 0 || payments is! List) return null;
  final matches = payments.whereType<Map>().where((p) {
    if (_status(p['status']) != 'paid' ||
        _cents(p['amount']) != total ||
        _day(p['paid_at']) == null ||
        (p['currency']?.toString().trim().toUpperCase() ?? '') != 'MYR') return false;
    if (_status(p['payment_gateway']) == 'hitpay') {
      final request = p['hitpay_payment_request_id']?.toString().trim() ?? '';
      final charge = p['transaction_reference']?.toString().trim() ?? '';
      return request.isNotEmpty && charge.isNotEmpty && charge != request;
    }
    return true; // Admin-recorded payments still require a paid record.
  }).toList();
  matches.sort((a, b) => DateTime.parse(a['paid_at'].toString())
      .compareTo(DateTime.parse(b['paid_at'].toString())));
  return matches.isEmpty ? null : matches.first;
}

bool overviewMatches(Map row, String metric, String period, DateTime now) {
  if (metric == 'revenue') {
    final payment = overviewPayment(row);
    return payment != null && overviewInPeriod(payment['paid_at'], now, period);
  }
  return overviewBooking(row) &&
      (metric != 'active' || overviewActive(row)) &&
      overviewInPeriod(_bookingDate(row), now, period);
}

String overviewRevenue(Iterable<Map> rows) {
  final cents = rows.fold<int>(0,
      (sum, row) => sum + (_cents(overviewPayment(row)?['amount']) ?? 0));
  return 'RM ${(cents / 100).toStringAsFixed(2)}';
}

bool overviewPendingReport(Map row) =>
    ['submitted', 'under review'].contains(_status(row['status']));

Map<String, Map<String, String>> overviewStats({
  required List<Map> bookings,
  required List<Map> reports,
  required int failedRefunds,
  required DateTime now,
}) {
  final pending = reports.where(overviewPendingReport).length;
  return {
    for (final period in ['Daily', 'Weekly', 'Monthly'])
      period: {
        'bookings': bookings.where((b) => overviewMatches(b, 'bookings', period, now)).length.toString(),
        'revenue': overviewRevenue(bookings.where((b) => overviewMatches(b, 'revenue', period, now))),
        'active': bookings.where((b) => overviewMatches(b, 'active', period, now)).length.toString(),
        'reports': pending.toString(),
        'failed': failedRefunds.toString(),
      },
  };
}
