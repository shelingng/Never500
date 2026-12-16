import 'package:flutter/material.dart';

import '../models/payment_result.dart';
import '../screens/payment_result_screen.dart';
import '../services/booking_service.dart';
import '../services/payment_return_store.dart';

/// Shown on the home page when HitPay sent the browser to `/` and a checkout
/// is still waiting to be verified or viewed.
class PaymentReceiptBanner extends StatefulWidget {
  final String email;
  final BookingService? bookingService;
  final PaymentReturnStore? store;

  const PaymentReceiptBanner({
    super.key,
    this.email = '',
    this.bookingService,
    this.store,
  });

  @override
  State<PaymentReceiptBanner> createState() => _PaymentReceiptBannerState();
}

class _PaymentReceiptBannerState extends State<PaymentReceiptBanner> {
  static const _green = Color(0xFF103B2B);
  static const _lime = Color(0xFFC5F84B);

  late final BookingService _service = widget.bookingService ?? BookingService();
  late final PaymentReturnStore _store =
      widget.store ?? PaymentReturnStore.instance;

  String? _bookingId;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final bookingId = await _store.read();
    if (!mounted) return;
    if (bookingId == null) {
      setState(() {
        _bookingId = null;
        _visible = false;
      });
      return;
    }
    try {
      final result = await _service.getHitpayPaymentStatus(bookingId);
      final kind = classifyPaymentResult(
        bookingStatus: result['bookingStatus']?.toString(),
        outcome: result['outcome']?.toString(),
        lastAttempt: result['lastAttempt']?.toString(),
      );
      if (!mounted) return;
      if (!paymentReceiptCanBeOpened(kind)) {
        await _store.clear();
        if (!mounted) return;
        setState(() {
          _bookingId = null;
          _visible = false;
        });
        return;
      }
      setState(() {
        _bookingId = bookingId;
        _visible = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _visible = false);
    }
  }

  Future<void> _openReceipt() async {
    final bookingId = _bookingId;
    if (bookingId == null) return;
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PaymentResultScreen(
          bookingId: bookingId,
          email: widget.email,
          bookingService: widget.bookingService,
          returnStore: _store,
        ),
      ),
    );
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible || _bookingId == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      child: Material(
        color: _green,
        borderRadius: BorderRadius.circular(16),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Your payment has been completed. View your booking receipt.',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                key: const ValueKey('view-payment-receipt'),
                style: FilledButton.styleFrom(
                  backgroundColor: _lime,
                  foregroundColor: _green,
                  minimumSize: const Size.fromHeight(46),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                onPressed: _openReceipt,
                child: const Text('View Payment Receipt'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
