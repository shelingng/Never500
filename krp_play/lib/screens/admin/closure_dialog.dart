import 'package:flutter/material.dart';

import '../../models/booking_order.dart'
    show formatRinggit, formatSessionTime, shortBookingReference;
import '../../services/closure_service.dart';

/// SCRUM-51: shows who is affected and how much to refund before sessions are
/// closed. Closes with the number of refunds created, or null when cancelled.
class ClosureDialog extends StatefulWidget {
  final String title; // facility and date
  final int sessions;
  final List<String> reasons;
  final Future<ClosurePreview> Function() loadPreview;
  final Future<int> Function(String reason, ClosurePreview seen) onClose;

  const ClosureDialog({
    super.key,
    required this.title,
    required this.sessions,
    required this.reasons,
    required this.loadPreview,
    required this.onClose,
  });

  @override
  State<ClosureDialog> createState() => _ClosureDialogState();
}

class _ClosureDialogState extends State<ClosureDialog> {
  static const _green = Color(0xFF173F32);
  static const _red = Color(0xFFB13D35);
  ClosurePreview? _preview;
  String? _reason;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({String? notice}) async {
    setState(() {
      _busy = true;
      _preview = null;
      _error = null;
    });
    ClosurePreview? preview;
    String? error = notice;
    try {
      preview = await widget.loadPreview();
    } catch (e) {
      error = ClosureService.errorMessage(e);
    }
    if (!mounted) return;
    setState(() {
      _preview = preview;
      _error = error;
      _busy = false;
    });
  }

  Future<void> _close() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final refunds = await widget.onClose(_reason!, _preview!);
      if (mounted) Navigator.pop(context, refunds);
    } catch (e) {
      if (!mounted) return;
      if (ClosureService.isPreviewChanged(e)) {
        return _load(
          notice:
              'The bookings changed while you were looking. '
              'Nothing was closed. Check the new list.',
        );
      }
      setState(() {
        _busy = false;
        _error = ClosureService.errorMessage(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    final canClose =
        !_busy &&
        preview != null &&
        preview.pendingHolds == 0 &&
        _reason != null;
    return AlertDialog(
      title: const Text('Close sessions'),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      insetPadding: const EdgeInsets.all(16),
      scrollable: true,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              widget.title,
              style: const TextStyle(
                color: _green,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              widget.sessions == 1
                  ? '1 session selected'
                  : '${widget.sessions} sessions selected',
              style: const TextStyle(color: Colors.black54, fontSize: 13),
            ),
            const SizedBox(height: 16),
            if (preview != null)
              _impact(preview)
            else if (_busy)
              const Center(child: CircularProgressIndicator(color: _green))
            else
              OutlinedButton(onPressed: _load, child: const Text('Try again')),
            if (preview != null) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<String>(
                initialValue: _reason,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Reason (students can see this)',
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final reason in widget.reasons)
                    DropdownMenuItem(value: reason, child: Text(reason)),
                ],
                onChanged: _busy ? null : (v) => setState(() => _reason = v),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Text(_error!, style: const TextStyle(color: _red)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy && preview != null
              ? null
              : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _red),
          onPressed: canClose ? _close : null,
          child: Text(
            _busy && preview != null
                ? (preview.affected.isEmpty
                      ? 'Closing...'
                      : 'Closing and refunding...')
                : preview == null || preview.affected.isEmpty
                ? 'Close sessions'
                : 'Close and refund ${formatRinggit(preview.refundTotal)}',
          ),
        ),
      ],
    );
  }

  Widget _impact(ClosurePreview preview) {
    if (preview.pendingHolds > 0) {
      return _box(const Color(0xFFFFF8E6), const Color(0xFF8A6100), const [
        Text(
          'Someone is paying for one of these sessions now. '
          'Wait up to 10 minutes, then try again.',
        ),
      ]);
    }
    if (preview.affected.isEmpty) {
      return _box(const Color(0xFFE8F5E9), const Color(0xFF2E7D32), const [
        Text('No bookings are affected. Nothing to refund.'),
      ]);
    }
    return _box(const Color(0xFFFDECEC), _red, [
      Text(
        preview.bookings == 1
            ? '1 booking will be affected'
            : '${preview.bookings} bookings will be affected',
        style: const TextStyle(
          color: _red,
          fontSize: 15,
          fontWeight: FontWeight.w800,
        ),
      ),
      for (final a in preview.affected)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      a.student,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    Text(
                      '${formatSessionTime(a.startTime)} · '
                      '${shortBookingReference(a.reference)}',
                      style: const TextStyle(
                        color: Colors.black54,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                formatRinggit(a.refund),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
        ),
      const Divider(height: 24),
      Row(
        children: [
          const Expanded(child: Text('Total to refund')),
          Text(
            formatRinggit(preview.refundTotal),
            style: const TextStyle(
              color: _red,
              fontSize: 18,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      const Text(
        'HitPay payments are refunded automatically when you close. This cannot '
        'be undone. Other payments are paid back by hand.',
        style: TextStyle(fontSize: 13),
      ),
    ]);
  }

  Widget _box(Color background, Color border, List<Widget> children) =>
      Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: background,
          border: Border(left: BorderSide(color: border, width: 4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: children,
        ),
      );
}
