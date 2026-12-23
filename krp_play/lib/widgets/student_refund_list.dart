import 'package:flutter/material.dart';

import 'refund_card.dart';
import 'summary_tile.dart';

/// The student's refunds: money still owed first, then money paid back.
/// Tapping a box shows only those; tapping it again shows all.
class StudentRefundList extends StatefulWidget {
  final List<RefundCard> refunds;

  const StudentRefundList({super.key, required this.refunds});

  /// Set by a notification's View button: true opens Refunded,
  /// false opens Not refunded. Used once, then cleared.
  static final ValueNotifier<bool?> requestedFilter = ValueNotifier(null);

  @override
  State<StudentRefundList> createState() => _StudentRefundListState();
}

class _StudentRefundListState extends State<StudentRefundList> {
  bool? _showRefunded; // null = show all

  @override
  void initState() {
    super.initState();
    _takeRequest();
    StudentRefundList.requestedFilter.addListener(_onRequest);
  }

  @override
  void dispose() {
    StudentRefundList.requestedFilter.removeListener(_onRequest);
    super.dispose();
  }

  void _takeRequest() {
    final wanted = StudentRefundList.requestedFilter.value;
    if (wanted == null) return;
    _showRefunded = wanted;
    StudentRefundList.requestedFilter.value = null;
  }

  void _onRequest() {
    if (StudentRefundList.requestedFilter.value == null) return;
    setState(_takeRequest);
  }

  void _toggle(bool refunded) => setState(
    () => _showRefunded = _showRefunded == refunded ? null : refunded,
  );

  @override
  Widget build(BuildContext context) {
    final refunded = widget.refunds
        .where((r) => r.status == 'refunded')
        .toList();
    final unpaid = widget.refunds.where((r) => r.status != 'refunded').toList();
    final shown = switch (_showRefunded) {
      null => [...unpaid, ...refunded],
      true => refunded,
      false => unpaid,
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: SummaryTile(
                count: unpaid.length,
                label: 'Not refunded',
                icon: Icons.hourglass_top,
                tint: const Color(0xFFFFF8E6),
                accent: const Color(0xFF8A6100),
                selected: _showRefunded == false,
                onTap: () => _toggle(false),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SummaryTile(
                count: refunded.length,
                label: 'Refunded',
                icon: Icons.check_circle_outline,
                tint: const Color(0xFFE7F0FA),
                accent: const Color(0xFF1D5B96),
                selected: _showRefunded == true,
                onTap: () => _toggle(true),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.all(32),
            child: Text(
              _showRefunded == true
                  ? 'No refunds paid back yet.'
                  : 'No refunds waiting. You are all paid back.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Color(0xFF66756D)),
            ),
          ),
        ...shown,
      ],
    );
  }
}
