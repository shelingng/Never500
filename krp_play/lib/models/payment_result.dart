/// How the result screen should look after the server has checked HitPay.
/// The browser redirect is never an input to this decision.
enum PaymentResultKind { checking, success, failed, cancelled, pending, refundDue }

PaymentResultKind classifyPaymentResult({
  String? bookingStatus,
  String? outcome,
  String? lastAttempt,
}) {
  final status = bookingStatus?.trim().toLowerCase() ?? '';
  final result = outcome?.trim().toLowerCase() ?? '';
  final attempt = lastAttempt?.trim().toLowerCase() ?? '';
  if (result == 'refund_required') return PaymentResultKind.refundDue;
  if (status == 'confirmed') return PaymentResultKind.success;
  if (result == 'canceled' || result == 'cancelled') {
    return PaymentResultKind.cancelled;
  }
  if (result == 'failed' || result == 'expired' || attempt == 'failed') {
    return PaymentResultKind.failed;
  }
  return PaymentResultKind.pending;
}

bool paymentResultIsResolved(PaymentResultKind kind) {
  return kind == PaymentResultKind.success ||
      kind == PaymentResultKind.failed ||
      kind == PaymentResultKind.cancelled ||
      kind == PaymentResultKind.refundDue;
}

/// Pending verification or a confirmed payment whose receipt is not yet closed.
bool paymentReceiptCanBeOpened(PaymentResultKind kind) {
  return kind == PaymentResultKind.pending ||
      kind == PaymentResultKind.success;
}

/// Booking id carried on our own return path. HitPay's `status` and
/// `reference` query values are ignored.
String? paymentReturnBookingId(Uri uri) {
  final path = uri.path.replaceAll(RegExp(r'/+$'), '');
  if (path != '/payment-result' && !path.endsWith('/payment-result')) {
    return null;
  }
  final id = uri.queryParameters['bookingId']?.trim() ?? '';
  final uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  if (!uuid.hasMatch(id)) return null;
  return id;
}
