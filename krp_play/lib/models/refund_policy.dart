// SCRUM-32: the cancellation and refund rules, in one place, so students and
// admins always read the same words. See docs/refund-policy.md.

/// Shown to students wherever cancellation or refunds are explained.
const String studentRefundPolicy =
    'You can cancel a booking before you pay. Paid bookings cannot be '
    'cancelled or refunded by students. If KRP closes a session you paid for, '
    'HitPay automatically sends your money back to your original payment '
    'method. If that is not possible, contact KRP to get it back by bank '
    "transfer, Touch 'n Go or cash.";

/// The short version at the top of Refund status.
const String refundStatusPolicy =
    'KRP refunds you if it closes or cancels a session you paid for, '
    'e.g. for maintenance or an event. The money goes back to the account '
    'you paid with. Check Not refunded / Refunded below. If your refund '
    'stays in Not refunded, contact KRP Play for a manual refund.';

/// Shown to students whose refund needs KRP's help.
const String krpContact = 'KRP Office: +60 7-553 3333';

/// How KRP gave the money back by hand. HitPay refunds are in hitpay_refund.dart.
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
  final match = RegExp(r'^RF-SESSION-([0-9a-fA-F]{8})-').firstMatch(reference);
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
  final String? itemId;
  final num amount;
  final String status; // awaiting_action | processing | refunded | failed
  final String reason;
  final DateTime? createdAt;
  final DateTime? completedAt;
  final bool viaHitpay; // HitPay can send it back to the original method
  final bool hitpayWaiting; // HitPay was asked but has not confirmed yet

  const OrderRefund({
    this.itemId,
    required this.amount,
    required this.status,
    this.reason = '',
    this.createdAt,
    this.completedAt,
    this.viaHitpay = false,
    this.hitpayWaiting = false,
  });

  factory OrderRefund.fromRow(
    Map<String, dynamic> row, {
    bool viaHitpay = false,
  }) => OrderRefund(
    itemId: row['booking_item_id']?.toString(),
    amount: num.tryParse(row['amount']?.toString() ?? '') ?? 0,
    status: (row['status'] ?? '').toString().trim().toLowerCase(),
    reason: (row['reason'] ?? '').toString().trim(),
    createdAt: DateTime.tryParse('${row['created_at']}'),
    completedAt: DateTime.tryParse('${row['completed_at']}'),
    viaHitpay: viaHitpay,
    hitpayWaiting:
        row['status'] == 'processing' && row['hitpay_sent_at'] != null,
  );

  String get _money => 'RM${amount.toStringAsFixed(2)}';

  bool get isRefunded => status == 'refunded';
  bool get isFailed => status == 'failed';

  /// Why the student gets money back, e.g. `KRP closed this session: Maintenance.`
  String get why {
    const closed = 'Facility closed by KRP Management: ';
    if (reason.startsWith(closed)) {
      return 'KRP closed this session: ${reason.substring(closed.length)}.';
    }
    return reason;
  }

  String get title => isRefunded
      ? '$_money paid back'
      : isFailed
      ? 'Refund $_money: delayed'
      : hitpayWaiting
      ? 'Refund $_money: being processed'
      : viaHitpay
      ? 'Refund $_money: coming'
      : 'You will get $_money back';

  /// What happens next. [formatDate] turns an instant into a readable date.
  String nextStep(DateTime now, String Function(DateTime) formatDate) {
    if (isRefunded) {
      final on = completedAt == null ? '' : ' on ${formatDate(completedAt!)}';
      return 'KRP paid you back$on. See the Refund status tab for details.';
    }
    if (isFailed) {
      return 'Please contact the KRP admin to get your money back. $krpContact';
    }
    if (hitpayWaiting || viaHitpay) {
      return 'It goes back to your original payment method. '
          'You do not need to do anything.';
    }
    final due = createdAt?.add(refundDays);
    if (due != null && due.isBefore(now)) {
      return 'This was due by ${formatDate(due)}. Please contact KRP.';
    }
    final by = due == null ? '' : ' You should be paid by ${formatDate(due)}.';
    return 'Please contact KRP now. KRP will ask for your account details '
        'or meet you in person to pay you back.$by';
  }
}
