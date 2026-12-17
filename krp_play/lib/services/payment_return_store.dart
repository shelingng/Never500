import 'package:shared_preferences/shared_preferences.dart';

import '../models/payment_result.dart';

/// Remembers the booking that was sent to HitPay. Same-tab checkout unloads
/// the page, so the id cannot live only in widget state.
class PaymentReturnStore {
  PaymentReturnStore({this.persist = true});

  static final PaymentReturnStore instance = PaymentReturnStore();
  static const storageKey = 'krp_hitpay_return_booking';

  final bool persist;
  String? _memory;

  Future<SharedPreferences?> _prefs() async {
    if (!persist) return null;
    try {
      return await SharedPreferences.getInstance();
    } catch (_) {
      return null;
    }
  }

  Future<void> remember(String bookingId) async {
    final id = bookingId.trim();
    if (paymentReturnBookingId(
          Uri(path: '/payment-result', queryParameters: {'bookingId': id}),
        ) ==
        null) {
      return;
    }
    _memory = id;
    final prefs = await _prefs();
    await prefs?.setString(storageKey, id);
  }

  Future<String?> read() async {
    final prefs = await _prefs();
    final stored = prefs?.getString(storageKey) ?? _memory;
    if (stored == null) return null;
    return paymentReturnBookingId(
      Uri(path: '/payment-result', queryParameters: {'bookingId': stored}),
    );
  }

  Future<void> clear() async {
    _memory = null;
    final prefs = await _prefs();
    await prefs?.remove(storageKey);
  }
}
