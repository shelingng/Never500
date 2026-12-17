import 'dart:async';

import 'package:flutter/material.dart';

import '../models/booking_order.dart';
import '../models/checkout_recovery.dart';
import '../models/payment_result.dart';
import '../services/booking_service.dart';
import '../services/payment_return_store.dart';
import 'booking_records_screen.dart';

/// Shown after HitPay sends the browser back. The booking is confirmed only
/// when hitpay-payment-status says so.
class PaymentResultScreen extends StatefulWidget {
  final String bookingId;
  final String email;
  final BookingService? bookingService;
  final VoidCallback? onHome;
  final Duration pollInterval;
  final int maxAutomaticChecks;
  final PaymentReturnStore? returnStore;

  const PaymentResultScreen({
    super.key,
    required this.bookingId,
    this.email = '',
    this.bookingService,
    this.onHome,
    this.pollInterval = const Duration(seconds: 2),
    this.maxAutomaticChecks = 6,
    this.returnStore,
  });

  @override
  State<PaymentResultScreen> createState() => _PaymentResultScreenState();
}

class _PaymentResultScreenState extends State<PaymentResultScreen>
    with SingleTickerProviderStateMixin {
  static const _green = Color(0xFF103B2B);
  static const _lime = Color(0xFFC5F84B);
  static const _muted = Color(0xFF65756C);
  static const _page = Color(0xFFF4F6F4);

  late final BookingService _service = widget.bookingService ?? BookingService();
  late final AnimationController _tick = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 450),
  );
  Timer? _poll;
  PaymentResultKind _kind = PaymentResultKind.checking;
  CheckoutRecovery? _details;
  int _checks = 0;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  @override
  void dispose() {
    _poll?.cancel();
    _tick.dispose();
    super.dispose();
  }

  Future<void> _check({bool manual = false}) async {
    if (!mounted || _busy) return;
    _poll?.cancel();
    setState(() {
      _busy = true;
      _error = null;
      if (manual) _kind = PaymentResultKind.checking;
    });
    try {
      final result = await _service.getHitpayPaymentStatus(widget.bookingId);
      final kind = classifyPaymentResult(
        bookingStatus: result['bookingStatus']?.toString(),
        outcome: result['outcome']?.toString(),
        lastAttempt: result['lastAttempt']?.toString(),
      );
      final details = _details ??
          await _service.getCheckoutForRecovery(
            bookingId: widget.bookingId,
          );
      if (!mounted) return;
      final checks = _checks + 1;
      final keepChecking = !manual &&
          kind == PaymentResultKind.pending &&
          checks < widget.maxAutomaticChecks;
      setState(() {
        _checks = checks;
        _details = details;
        _kind = keepChecking ? PaymentResultKind.checking : kind;
        _busy = false;
      });
      if (kind == PaymentResultKind.success) _tick.forward(from: 0);
      if (!keepChecking && paymentResultIsResolved(kind)) {
        await (widget.returnStore ?? PaymentReturnStore.instance).clear();
      }
      if (keepChecking) {
        _poll = Timer(widget.pollInterval, () => _check());
      }
    } on PaymentException catch (error) {
      if (!mounted) return;
      _finishCheckWithError(error.message, manual);
    } catch (_) {
      if (!mounted) return;
      _finishCheckWithError(
        'Could not check the payment status. Try again.',
        manual,
      );
    }
  }

  void _finishCheckWithError(String message, bool manual) {
    final checks = _checks + 1;
    final keepChecking = !manual && checks < widget.maxAutomaticChecks;
    setState(() {
      _checks = checks;
      _error = keepChecking ? null : message;
      _kind = keepChecking
          ? PaymentResultKind.checking
          : PaymentResultKind.pending;
      _busy = false;
    });
    if (keepChecking) _poll = Timer(widget.pollInterval, () => _check());
  }

  void _home() {
    final navigator = Navigator.of(context);
    if (navigator.canPop()) {
      navigator.pop(_kind == PaymentResultKind.success);
      return;
    }
    widget.onHome?.call();
  }

  void _bookings() {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => BookingRecordsScreen(email: widget.email),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _page,
      appBar: AppBar(
        backgroundColor: _green,
        foregroundColor: Colors.white,
        automaticallyImplyLeading: false,
        title: const Text(
          'Payment',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
      ),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: switch (_kind) {
                PaymentResultKind.checking => _loading(),
                PaymentResultKind.success => _success(),
                PaymentResultKind.failed => _ended(
                  icon: Icons.error_outline,
                  color: const Color(0xFF8A3B2A),
                  title: 'Payment not completed',
                  message:
                      'The sandbox payment was not completed. No live money was taken. You can return to facilities and try again.',
                ),
                PaymentResultKind.cancelled => _ended(
                  icon: Icons.cancel_outlined,
                  color: const Color(0xFF8A5A00),
                  title: 'Payment cancelled',
                  message:
                      'The sandbox checkout was cancelled. Your booking is not confirmed.',
                ),
                PaymentResultKind.refundDue => _ended(
                  icon: Icons.replay_outlined,
                  color: const Color(0xFF8A5A00),
                  title: 'Payment needs a refund',
                  message:
                      'The payment arrived after the hold expired. A refund has been opened. The booking was not confirmed.',
                ),
                PaymentResultKind.pending => _pending(),
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _banner() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF4D6),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFFE2B93B)),
      ),
      child: const Text(
        'SANDBOX / TEST PAYMENT',
        textAlign: TextAlign.center,
        style: TextStyle(
          fontWeight: FontWeight.bold,
          letterSpacing: 0.4,
          color: Color(0xFF7A5B00),
        ),
      ),
    );
  }

  Widget _loading() {
    return Column(
      children: [
        _banner(),
        const SizedBox(height: 28),
        const CircularProgressIndicator(color: _green),
        const SizedBox(height: 16),
        const Text(
          'Checking your payment',
          style: TextStyle(
            color: _green,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'Returning from HitPay does not confirm the booking. We are asking the server.',
          textAlign: TextAlign.center,
          style: TextStyle(color: _muted),
        ),
      ],
    );
  }

  Widget _success() {
    final order = _details?.order;
    return Container(
      key: const ValueKey('payment-success-card'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE2E8E4)),
      ),
      child: Column(
        children: [
          _banner(),
          const SizedBox(height: 18),
          ScaleTransition(
            scale: CurvedAnimation(parent: _tick, curve: Curves.easeOutBack),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: const BoxDecoration(
                color: Color(0xFFE8F5E9),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.check_rounded,
                size: 36,
                color: Color(0xFF2E7D32),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Text(
            'Payment Successful',
            style: TextStyle(
              color: _green,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          const Text(
            'Sandbox test payment received. No live money was charged.',
            textAlign: TextAlign.center,
            style: TextStyle(color: _muted, fontSize: 13),
          ),
          const SizedBox(height: 16),
          _row('Reference', order?.reference ?? 'Saved with your booking'),
          _row(
            'Facility',
            order == null || order.sessions.isEmpty
                ? 'Saved with your booking'
                : order.sessions.map((s) => s.facilityName).toSet().join(', '),
          ),
          _row(
            'Date and time',
            order == null || order.sessions.isEmpty
                ? 'Saved with your booking'
                : order.sessions
                      .map(
                        (s) =>
                            '${formatKlDate(s.date)} · ${s.interval}',
                      )
                      .join('\n'),
          ),
          _row(
            'Amount',
            order == null ? 'MYR' : formatRinggit(order.total),
          ),
          const SizedBox(height: 18),
          _button('View My Bookings', _bookings, filled: true),
          const SizedBox(height: 8),
          _button('Back to Home', _home, filled: false),
        ],
      ),
    );
  }

  Widget _pending() {
    return Column(
      children: [
        _banner(),
        const SizedBox(height: 24),
        const Icon(Icons.hourglass_top, color: _green, size: 42),
        const SizedBox(height: 12),
        const Text(
          'Payment not confirmed yet',
          textAlign: TextAlign.center,
          style: TextStyle(
            color: _green,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          _error ??
              'The server has not confirmed this sandbox payment. It is not marked successful.',
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted),
        ),
        const SizedBox(height: 18),
        _button(
          _busy ? 'Checking...' : 'Check Payment Status',
          _busy ? null : () => _check(manual: true),
          filled: true,
        ),
        const SizedBox(height: 8),
        _button('Back to facilities', _home, filled: false),
      ],
    );
  }

  Widget _ended({
    required IconData icon,
    required Color color,
    required String title,
    required String message,
  }) {
    return Column(
      children: [
        _banner(),
        const SizedBox(height: 24),
        Icon(icon, color: color, size: 42),
        const SizedBox(height: 12),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: color,
            fontSize: 22,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 8),
        Text(
          message,
          textAlign: TextAlign.center,
          style: const TextStyle(color: _muted),
        ),
        const SizedBox(height: 18),
        _button('Back to facilities', _home, filled: true),
      ],
    );
  }

  Widget _row(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(label, style: const TextStyle(color: _muted)),
          ),
          Expanded(
            child: Text(
              value,
              style: const TextStyle(
                color: _green,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _button(String label, VoidCallback? onPressed, {required bool filled}) {
    final child = Text(label);
    if (filled) {
      return SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: _green,
            foregroundColor: _lime,
          ),
          onPressed: onPressed,
          child: child,
        ),
      );
    }
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton(onPressed: onPressed, child: child),
    );
  }
}
