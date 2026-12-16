// SCRUM-32: the cancellation and refund rules, in one place, so students and
// admins always read the same words. See docs/refund-policy.md.

/// Shown to students wherever cancellation or refunds are explained.
const String studentRefundPolicy =
    'You can cancel a booking before you pay. Paid bookings cannot be '
    'cancelled or refunded by students. If KRP closes a session you paid for, '
    'KRP refunds that session by hand.';

/// How KRP gave the money back. Refunds are never sent by the payment gateway.
/// Each method comes with the photo the admin should attach.
const Map<String, String> manualRefundMethods = {
  "Touch 'n Go": "Attach a screenshot of the Touch 'n Go transfer.",
  'Cash':
      'Attach a photo of the student receiving the cash. Ask the student first.',
  'Bank transfer':
      'Attach a screenshot of the transfer. Hide the account number.',
};

/// KRP pays a refund back within this time.
const Duration refundDays = Duration(days: 7);

/// `RF-SESSION-fbbacf77-...` becomes `RF-FBBACF77`; others stay as they are.
String shortRefundReference(String reference) {
  final match = RegExp(
    r'^RF-SESSION-([0-9a-fA-F]{8})-',
  ).firstMatch(reference);
  return match == null ? reference : 'RF-${match.group(1)!.toUpperCase()}';
}

/// Admin filter names and the saved statuses they cover.
const Map<String, List<String>> refundFilters = {
  'All': [],
  'To refund': ['awaiting_action', 'processing'],
  'Refunded': ['refunded'],
  'Could not refund': ['failed'],
};

/// The text saved in `refunds.manual_remark`: `Cash` or `Cash - at counter`.
String refundRecord(String method, String note) =>
    note.trim().isEmpty ? method : '$method - ${note.trim()}';

/// A booking is fully refunded only when nothing in it can still be played and
/// no other refund for it is waiting. Otherwise one refunded session would
/// hide the sessions that are still on.
bool isBookingFullyRefunded({
  required Iterable<String> sessionStatuses,
  required Iterable<String> otherRefundStatuses,
}) {
  String clean(String s) => s.trim().toLowerCase();
  return !sessionStatuses
          .map(clean)
          .any((s) => s == 'confirmed' || s == 'pending_payment') &&
      otherRefundStatuses.map(clean).every((s) => s == 'refunded');
}

/// One refund of an order, as shown on the student's booking card.
class OrderRefund {
  final num amount;
  final String status; // awaiting_action | processing | refunded | failed

  const OrderRefund({required this.amount, required this.status});

  factory OrderRefund.fromRow(Map<String, dynamic> row) => OrderRefund(
    amount: num.tryParse(row['amount']?.toString() ?? '') ?? 0,
    status: (row['status'] ?? '').toString().trim().toLowerCase(),
  );

  String get label {
    final money = 'RM${amount.toStringAsFixed(2)}';
    return switch (status) {
      'refunded' => 'Refund $money: paid back',
      'processing' => 'Refund $money: processing',
      'failed' => 'Refund $money: not completed, contact KRP',
      _ => 'Refund $money: waiting for KRP',
    };
  }
}
