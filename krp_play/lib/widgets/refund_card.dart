import 'package:flutter/material.dart';

import '../models/booking_order.dart' show formatKlDate, formatKlInstant;
import '../models/refund_policy.dart';
import '../services/refund_proof.dart';
import 'report_status.dart';

/// Opens the proof photo through a short-lived private link.
class _ProofDialog extends StatefulWidget {
  final String path;
  const _ProofDialog(this.path);

  @override
  State<_ProofDialog> createState() => _ProofDialogState();
}

class _ProofDialogState extends State<_ProofDialog> {
  late final Future<String> _link = Future.sync(
    () => RefundProof.link(widget.path),
  );

  @override
  Widget build(BuildContext context) {
    const failed = Padding(
      padding: EdgeInsets.all(24),
      child: Text('The photo could not be opened. Please try again.'),
    );
    return AlertDialog(
      title: const Text('Refund proof'),
      backgroundColor: Colors.white,
      content: SizedBox(
        width: 640,
        height: MediaQuery.sizeOf(context).height * 0.55,
        child: Center(
          child: FutureBuilder<String>(
            future: _link,
            builder: (_, snapshot) {
              if (snapshot.hasError) return failed;
              if (!snapshot.hasData) return const CircularProgressIndicator();
              return InteractiveViewer(
                child: Image.network(
                  snapshot.data!,
                  fit: BoxFit.contain,
                  semanticLabel: 'Refund proof photo',
                  errorBuilder: (_, _, _) => failed,
                ),
              );
            },
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// SCRUM-32: one refund, with the same look for students and admins.
/// Admins pass [student], [onRecord] and [onFailed], and [onHitpay] when HitPay
/// can send this refund (SCRUM-91). Leave [onRecord] out while HitPay should be
/// tried first, so there is only one button.
class RefundCard extends StatelessWidget {
  final String reference;
  final num amount;
  final String status; // awaiting_action | processing | refunded | failed
  final String facility;
  final String session;
  final String reason;
  final String remark;
  final String proofPath;
  final String failureReason;
  final DateTime? createdAt;
  final DateTime? completedAt;
  final String? student;
  final VoidCallback? onRecord;
  final VoidCallback? onFailed;
  final VoidCallback? onHitpay;
  final String hitpayRefundId;
  final String adminNote; // why HitPay said no; admins only

  /// Paid through HitPay, so the money goes back to the original method.
  final bool viaHitpay;

  /// HitPay had not confirmed the student's payment; tried again later.
  final bool hitpayLater;

  /// HitPay was asked but has not confirmed yet, so it must not be paid by hand.
  final bool hitpayWaiting;

  const RefundCard({
    super.key,
    required this.reference,
    required this.amount,
    required this.status,
    required this.facility,
    required this.session,
    this.reason = '',
    this.remark = '',
    this.proofPath = '',
    this.failureReason = '',
    this.createdAt,
    this.completedAt,
    this.student,
    this.onRecord,
    this.onFailed,
    this.onHitpay,
    this.hitpayRefundId = '',
    this.adminNote = '',
    this.viaHitpay = false,
    this.hitpayLater = false,
    this.hitpayWaiting = false,
  });

  @override
  Widget build(BuildContext context) {
    const ink = Color(0xFF1A332C);
    final admin = student != null;
    final refunded = status == 'refunded';
    final failed = status == 'failed';
    final due = createdAt?.add(refundDays);
    final overdue = due != null && due.isBefore(DateTime.now());
    final (color, icon, label) = refunded
        ? (const Color(0xFF1D5B96), Icons.check_circle, 'Refunded')
        : failed
        ? (
            const Color(0xFFB13D35),
            Icons.error,
            !admin
                ? 'Refund delayed'
                : viaHitpay
                ? 'HitPay refund failed'
                : 'Could not refund',
          )
        : (
            const Color(0xFF946000),
            Icons.schedule,
            hitpayWaiting
                ? (admin ? 'Waiting for HitPay' : 'Refund being processed')
                : admin
                ? 'To refund'
                : viaHitpay
                ? 'Refund coming'
                : 'Contact KRP',
          );
    final note = refunded
        ? remark
        : failed
        ? [
            if (!viaHitpay || admin) failureReason,
            if (admin) adminNote,
            if (!admin)
              'Please contact the KRP admin to get your money back. $krpContact',
          ].where((line) => line.isNotEmpty).join('\n')
        : '';

    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 16),
      elevation: 2,
      shadowColor: const Color(0x331A332C),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatusBanner(
            color: color,
            icon: icon,
            label: label,
            trailing: shortRefundReference(reference),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'RM ${amount.toStringAsFixed(2)}',
                  style: const TextStyle(
                    color: ink,
                    fontSize: 24,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                if (admin) ReportMetaRow(Icons.person_outline, student!),
                ReportMetaRow(Icons.place_outlined, facility),
                if (session.isNotEmpty)
                  ReportMetaRow(Icons.event_note_outlined, session),
                if (admin && !refunded && due != null)
                  ReportMetaRow(
                    overdue ? Icons.warning_amber : Icons.flag_outlined,
                    '${overdue ? 'Overdue, was due' : 'Pay back by'} '
                    '${formatKlDate(due.toUtc().add(const Duration(hours: 8)))}',
                    color: overdue ? const Color(0xFFB13D35) : null,
                  ),
                if (reason.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    reason,
                    style: const TextStyle(
                      color: Color(0xFF66756D),
                      fontSize: 12,
                    ),
                  ),
                ],
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.08),
                      border: Border(left: BorderSide(color: color, width: 4)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          note,
                          style: const TextStyle(color: ink, fontSize: 14),
                        ),
                        if (refunded && completedAt != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            'Paid back ${formatKlInstant(completedAt!)}',
                            style: const TextStyle(
                              color: Color(0xFF66756D),
                              fontSize: 12,
                            ),
                          ),
                        ],
                        if (admin && refunded && hitpayRefundId.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          SelectableText(
                            'HitPay refund ID: $hitpayRefundId',
                            style: const TextStyle(
                              color: Color(0xFF66756D),
                              fontSize: 12,
                            ),
                          ),
                        ],
                        if (refunded && proofPath.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          OutlinedButton.icon(
                            onPressed: () => showDialog<void>(
                              context: context,
                              builder: (_) => _ProofDialog(proofPath),
                            ),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: color,
                            ),
                            icon: const Icon(Icons.image_outlined, size: 18),
                            label: const Text('View photo'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
                if (admin && hitpayLater) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'This payment is too new for HitPay to refund. It is usually '
                    'ready after a day or two. The app tries again by itself '
                    'while an admin has it open.',
                    style: TextStyle(color: ink, fontSize: 14),
                  ),
                ],
                if (hitpayWaiting) ...[
                  const SizedBox(height: 12),
                  Text(
                    admin
                        ? 'HitPay has not confirmed this refund yet. Check it '
                              'again before doing anything else.'
                        : 'Your refund is being sent to your original payment '
                              'method.',
                    style: const TextStyle(color: ink, fontSize: 14),
                  ),
                ] else if (!admin && viaHitpay && !refunded && !failed) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Your money goes back to your original payment method. '
                    'You do not need to do anything.',
                    style: TextStyle(color: ink, fontSize: 14),
                  ),
                ] else if (!admin && !refunded && !failed) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Please contact KRP to arrange your refund. $krpContact',
                    style: TextStyle(color: ink, fontSize: 14),
                  ),
                ],
                if (!admin && viaHitpay && !failed) ...[
                  const SizedBox(height: 12),
                  for (final (done, step) in [
                    (true, 'Session closed'),
                    (hitpayWaiting || refunded, 'Refund sent'),
                    (refunded, 'Refunded'),
                  ])
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Row(
                        children: [
                          Icon(
                            done
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked,
                            size: 18,
                            color: done
                                ? const Color(0xFF2E7D32)
                                : const Color(0xFF9AA8A0),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            step,
                            style: TextStyle(
                              color: done ? ink : const Color(0xFF66756D),
                              fontSize: 13,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                if (onHitpay != null && !refunded) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onHitpay,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF173F32),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: Icon(
                      hitpayWaiting ? Icons.sync : Icons.undo,
                      size: 18,
                    ),
                    label: Text(
                      hitpayWaiting
                          ? 'Check again'
                          : failed
                          ? 'Try HitPay again'
                          : 'Refund with HitPay',
                    ),
                  ),
                ],
                if (onRecord != null && !refunded && !hitpayWaiting) ...[
                  SizedBox(height: onHitpay == null ? 16 : 8),
                  FilledButton.icon(
                    onPressed: onRecord,
                    style: FilledButton.styleFrom(
                      backgroundColor: onHitpay == null
                          ? const Color(0xFF173F32)
                          : const Color(0xFFEFF4EF),
                      foregroundColor: onHitpay == null
                          ? Colors.white
                          : const Color(0xFF173F32),
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    icon: const Icon(Icons.payments_outlined, size: 18),
                    label: Text(
                      onHitpay == null ? 'Record refund' : 'Refund manually',
                    ),
                  ),
                  if (onFailed != null && !failed)
                    TextButton(
                      onPressed: onFailed,
                      style: TextButton.styleFrom(
                        foregroundColor: const Color(0xFFB13D35),
                      ),
                      child: const Text('Payment failed, try again later'),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
