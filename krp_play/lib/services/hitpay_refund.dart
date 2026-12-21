import 'package:supabase_flutter/supabase_flutter.dart';

/// SCRUM-91: refunds sent through the HitPay sandbox. The server checks the
/// admin, sets the amount and talks to HitPay; the app only sends the refund id.
class HitpayRefund {
  /// True when HitPay can refund the payment of [refund].
  /// Same rule as `claim_hitpay_refund`, which has the final say.
  static bool available(
    Map<String, dynamic> refund,
    List<Map<String, dynamic>> payments,
  ) {
    bool paid(Map<String, dynamic> p) => p['status'] == 'paid';
    final own = payments.where(
      (p) => p['booking_id'] == refund['booking_id'] && paid(p),
    );
    final linked = own.where((p) => p['id'] == refund['payment_id']);
    return (linked.isEmpty ? own : linked).any(
      (p) =>
          p['payment_gateway'] == 'hitpay' &&
          p['hitpay_payment_method'] != 'duitnow' && // HitPay cannot refund it
          p['hitpay_payment_request_id'] != null,
    );
  }

  /// HitPay was asked, but has not confirmed the refund yet.
  static bool isWaiting(Map<String, dynamic> refund) =>
      refund['status'] == 'processing' && refund['hitpay_sent_at'] != null;

  /// Right after closing sessions: sends every refund HitPay can send. Never
  /// throws, because the sessions are already closed. Whatever was not sent stays
  /// on the Refunds page.
  static Future<AutoRefundResult> sendForSessions(List<String> itemIds) async {
    final result = AutoRefundResult();
    if (itemIds.isEmpty) return result;
    try {
      final db = Supabase.instance.client;
      final refunds = await db
          .from('refunds')
          .select('id, booking_id, payment_id')
          .eq('status', 'awaiting_action')
          .inFilter('booking_item_id', itemIds);
      final payments = await loadPayments(refunds);
      for (final refund in refunds) {
        if (!available(refund, payments)) {
          result.manual++;
          continue;
        }
        try {
          final status = await send(refund['id'].toString());
          switch (status) {
            case 'refunded':
              result.refunded++;
            case 'later':
              result.later++;
            default:
              result.waiting++;
          }
        } on HitpayRefundException {
          result.failed++;
        }
      }
    } catch (_) {
      result.incomplete = true;
    }
    return result;
  }

  /// The paid payments of these refunds' bookings, for [available].
  static Future<List<Map<String, dynamic>>> loadPayments(
    List<Map<String, dynamic>> refunds,
  ) async {
    final bookingIds = {
      for (final r in refunds)
        if (r['booking_id'] != null) r['booking_id'].toString(),
    };
    if (bookingIds.isEmpty) return [];
    return Supabase.instance.client
        .from('payments')
        .select(
          'id, booking_id, status, payment_gateway, hitpay_payment_method, '
          'hitpay_payment_request_id',
        )
        .eq('status', 'paid')
        .inFilter('booking_id', bookingIds.toList());
  }

  /// HitPay had not confirmed the student's payment yet; tried again later.
  static bool isLater(Map<String, dynamic> refund) =>
      refund['status'] == 'processing' &&
      refund['hitpay_sent_at'] == null &&
      refund['hitpay_retry_at'] != null;

  /// Returns `refunded`, `later` when the payment is too new to refund, or
  /// `processing` when HitPay has not confirmed the refund yet.
  /// Throws a [HitpayRefundException] with a message for the admin.
  static Future<String> send(String refundId) async {
    try {
      final response = await Supabase.instance.client.functions.invoke(
        'refund-hitpay-payment',
        body: {'refundId': refundId},
      );
      final data = response.data;
      final status = data is Map ? data['status']?.toString() : null;
      if (status != null) return status;
    } on FunctionException catch (error) {
      final details = error.details;
      if (details is Map && details['error'] != null) {
        throw HitpayRefundException(details['error'].toString());
      }
      if (error.status == 404) {
        throw const HitpayRefundException(
          'HitPay refunds are not set up yet. Deploy refund-hitpay-payment in Supabase.',
        );
      }
    } catch (_) {
      // The refund may have been sent before the connection was lost.
    }
    throw const HitpayRefundException(
      'No answer from the server. Refresh the page and check this refund '
      'before trying again.',
    );
  }
}

/// What happened to the refunds of the sessions that were just closed.
class AutoRefundResult {
  int refunded = 0, later = 0, waiting = 0, failed = 0, manual = 0;
  bool incomplete = false;

  String get message => [
    if (refunded > 0) '$refunded refunded through HitPay.',
    if (later > 0) '$later will be refunded once HitPay confirms the payment.',
    if (waiting > 0) '$waiting waiting for HitPay.',
    if (failed > 0) '$failed could not be sent. Check Refund Management.',
    if (manual > 0) '$manual to refund by hand.',
    if (incomplete) 'Check Refund Management for the refunds.',
  ].join(' ');
}

class HitpayRefundException implements Exception {
  final String message;
  const HitpayRefundException(this.message);
  @override
  String toString() => message;
}
