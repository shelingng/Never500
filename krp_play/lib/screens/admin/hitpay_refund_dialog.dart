import 'package:flutter/material.dart';

import '../../services/hitpay_refund.dart';

/// SCRUM-91: the admin confirms before HitPay sends the money back.
/// Closes with the new status, or null when the admin cancels.
class HitpayRefundDialog extends StatefulWidget {
  final String refundReference;
  final String amount;
  final String student;
  final String session;
  final Future<String> Function() onSend;

  const HitpayRefundDialog({
    super.key,
    required this.refundReference,
    required this.amount,
    required this.student,
    required this.session,
    required this.onSend,
  });

  @override
  State<HitpayRefundDialog> createState() => _HitpayRefundDialogState();
}

class _HitpayRefundDialogState extends State<HitpayRefundDialog> {
  static const _green = Color(0xFF173F32);
  bool _sending = false;
  String? _error;

  Future<void> _send() async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      final status = await widget.onSend();
      if (mounted) Navigator.pop(context, status);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _sending = false;
        _error = error is HitpayRefundException
            ? error.message
            : 'The refund could not be sent. Refresh the page and check it.';
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_sending,
    child: AlertDialog(
      title: const Text('Refund with HitPay'),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            widget.amount,
            style: const TextStyle(
              color: _green,
              fontSize: 24,
              fontWeight: FontWeight.w800,
            ),
          ),
          Text(
            widget.refundReference,
            style: const TextStyle(color: Colors.grey, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Text(widget.student),
          Text(widget.session),
          const SizedBox(height: 12),
          const Text(
            'HitPay sends this back to the card or account the student paid '
            'with. It cannot be undone.',
          ),
          const SizedBox(height: 8),
          const Text(
            'Sandbox: no real money moves.',
            style: TextStyle(color: Colors.black54, fontSize: 13),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!, style: const TextStyle(color: Color(0xFFB13D35))),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _sending ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _green),
          onPressed: _sending ? null : _send,
          child: Text(_sending ? 'Sending...' : 'Send refund'),
        ),
      ],
    ),
  );
}
