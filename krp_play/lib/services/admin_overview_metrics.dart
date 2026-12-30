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

/// Returns the calendar range for Daily (today), Weekly (Sun-Sat), or Monthly (1st-end of month).
({DateTime start, DateTime end}) overviewPeriodRange(
  DateTime now,
  String period,
) {
  final today = malaysiaDay(now);
  if (period == 'Daily') {
    return (start: today, end: today);
  }
  if (period == 'Weekly') {
    // Dart weekday: Mon=1 .. Sat=6, Sun=7. Using % 7 makes Sunday=0.
    final sunday = today.subtract(Duration(days: today.weekday % 7));
    final saturday = sunday.add(const Duration(days: 6));
    return (start: sunday, end: saturday);
  }
  final firstOfMonth = DateTime.utc(today.year, today.month, 1);
  final lastOfMonth = DateTime.utc(today.year, today.month + 1, 0);
  return (start: firstOfMonth, end: lastOfMonth);
}

/// Readable date range label for the Admin Dashboard subtitle.
String overviewPeriodLabel(DateTime now, String period) {
  final range = overviewPeriodRange(now, period);
  String fmt(DateTime d) => '${d.day}/${d.month}/${d.year}';
  if (period == 'Daily') {
    return 'Today (${fmt(range.start)})';
  }
  if (period == 'Weekly') {
    return '${fmt(range.start)} -${fmt(range.end)}';
  }
  const months = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];
  return '${months[range.start.month - 1]}${range.start.year}';
}

bool overviewInPeriod(Object? value, DateTime now, String period) {
  final date = _day(value);
  if (date == null) return false;
  final range = overviewPeriodRange(now, period);
  return !date.isBefore(range.start) && !date.isAfter(range.end);
}

String overviewDateLabel(Object? value) {
  final day = _day(value);
  return day == null ? 'Unavailable' : day.toIso8601String().split('T').first;
}

// Prefer persisted sessions. The checkout payload/top-level date are only
// fallbacks for older/manual bookings without linked slot records.
List<DateTime> overviewSessionDays(Map row, {bool activeOnly = false}) {
  final items = row['booking_items'];
  final persisted = <({DateTime day, bool active})>[];
  if (items is List) {
    for (final item in items.whereType()) {
      final slot = item['time_slots'];
      final day = _day(slot is Map ? slot['slot_date'] : null);
      if (day == null) continue;
      persisted.add((
        day: day,
        active: ['confirmed', 'paid', 'booked']
            .contains(_status(item['status'] ?? row['status'])),
      ));
    }
  }
  final days = <DateTime>{};
  if (persisted.isNotEmpty) {
    days.addAll(
      persisted
          .where((item) => !activeOnly || item.active)
          .map((item) => item.day),
    );
  } else {
    final payload = row['checkout_payload'];
    if (payload is List) {
      for (final item in payload.whereType()) {
        final day = _day(item['booking_date'] ?? item['date']);
        if (day != null) days.add(day);
      }
    }
    final top = _day(row['booking_date']);
    if (top != null) days.add(top);
  }
  return days.toList()..sort();
}

Object? overviewSessionDate(Map row) {
  final days = overviewSessionDays(row);
  return days.isEmpty ? null : days.first.toIso8601String().split('T').first;
}

String overviewBookingLabel(Map row) {
  final days = overviewSessionDays(row);
  if (days.isEmpty) return 'Created · ${overviewDateLabel(row['created_at'])}';
  String label(DateTime day) => day.toIso8601String().split('T').first;
  return days.length == 1
      ? 'Booking date · ${label(days.first)}'
      : 'Booking dates · ${days.map(label).join(', ')}';
}

// Each row represents a payment attempt, not a unique reservation. Amounts
// without an explicit currency are never added to the MYR total.
List<({String reference, String gateway, String date})> overviewMissingCurrency(
  Iterable bookings,
  String period,
  DateTime now,
) {
  final result = <({String reference, String gateway, String date})>[];
  for (final row in bookings) {
    final payments = row['payments'];
    if (row['is_demo'] == true || payments is! List) continue;
    for (final payment in payments.whereType()) {
      if (_status(payment['status']) != 'paid' ||
          (payment['currency'] ?? '').toString().trim().isNotEmpty ||
          !overviewInPeriod(payment['paid_at'], now, period)) {
        continue;
      }
      result.add((
        reference: (row['booking_reference'] ?? row['id'] ?? 'Unknown')
            .toString(),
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
  final matches = payments.whereType().where((p) {
    if (_status(p['status']) != 'paid' ||
        _cents(p['amount']) != total ||
        _day(p['paid_at']) == null ||
        (p['currency']?.toString().trim().toUpperCase() ?? '') != 'MYR') {
      return false;
    }
    if (_status(p['payment_gateway']) == 'hitpay') {
      final request = p['hitpay_payment_request_id']?.toString().trim() ?? '';
      final charge = p['transaction_reference']?.toString().trim() ?? '';
      return request.isNotEmpty && charge.isNotEmpty && charge != request;
    }
    return true; // Admin-recorded payments still require a paid record.
  }).toList();
  matches.sort(
    (a, b) => DateTime.parse(a['paid_at'].toString())
        .compareTo(DateTime.parse(b['paid_at'].toString())),
  );
  return matches.isEmpty ? null : matches.first;
}

bool overviewMatches(Map row, String metric, String period, DateTime now) {
  if (metric == 'revenue') {
    final payment = overviewPayment(row);
    return payment != null && overviewInPeriod(payment['paid_at'], now, period);
  }
  if (!overviewBooking(row) || (metric == 'active' && !overviewActive(row))) {
    return false;
  }
  final dates = overviewSessionDays(row, activeOnly: metric == 'active');
  if (dates.isNotEmpty) {
    // Count each order once per selected period, regardless of session count.
    return dates.any(
      (day) => overviewInPeriod(
        day.toIso8601String().split('T').first,
        now,
        period,
      ),
    );
  }
  // Do not count an order as active when all persisted sessions are cancelled.
  if (overviewSessionDays(row).isNotEmpty) return false;
  return overviewInPeriod(row['created_at'], now, period);
}

String overviewRevenue(Iterable rows) {
  final cents = rows.fold<int>(
    0,
    (sum, row) => sum + (_cents(overviewPayment(row)?['amount']) ?? 0),
  );
  return 'RM ${(cents / 100).toStringAsFixed(2)}';
}

bool overviewPendingReport(Map row) =>
    ['submitted', 'under review'].contains(_status(row['status']));

Map<String, Map<String, String>> overviewStats({
  required List bookings,
  required List reports,
  required int failedRefunds,
  required DateTime now,
}) {
  final pending = reports.where((r) => overviewPendingReport(r)).length;
  return {
    for (final period in ['Daily', 'Weekly', 'Monthly'])
      period: {
        'bookings': bookings
            .where((b) => overviewMatches(b, 'bookings', period, now))
            .length
            .toString(),
        'revenue': overviewRevenue(
          bookings.where((b) => overviewMatches(b, 'revenue', period, now)),
        ),
        'active': bookings
            .where((b) => overviewMatches(b, 'active', period, now))
            .length
            .toString(),
        'reports': pending.toString(),
        'failed': failedRefunds.toString(),
      },
  };
}