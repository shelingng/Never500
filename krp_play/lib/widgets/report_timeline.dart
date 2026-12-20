// SCRUM-58: what happened to a student's report, step by step.
// Only facts saved in public.reports are shown: when it was sent, its
// current status, and when an admin last answered (reviewed_at).
import 'package:flutter/material.dart';

import '../models/booking_order.dart' show formatKlInstant;
import 'report_status.dart' show reportStatusStyle;

/// One step of the timeline. [when] is null when the time is not known.
typedef ReportStep = ({String label, String? when, bool done});

/// The steps for a report: Sent, Being checked, Closed (Resolved/Rejected).
List<ReportStep> reportTimelineSteps({
  required String status,
  required String sentAt,
  DateTime? respondedAt,
}) {
  final answered = respondedAt == null ? null : formatKlInstant(respondedAt);
  final finished = status == 'Resolved' || status == 'Rejected';
  return [
    (label: 'Sent', when: sentAt, done: true),
    (
      label: 'Being checked',
      when: status == 'Under Review' ? answered : null,
      done: status == 'Under Review' || finished,
    ),
    (
      label: 'Closed', // Resolved or Rejected is shown in the status banner
      when: finished ? answered : null,
      done: finished,
    ),
  ];
}

/// A report outcome is not a payment or refund result. Said in plain words
/// so "Resolved" is never read as "money returned".
const reportNotRefundNote =
    'A report decision does not change any payment. '
    'Refunds, if any, are listed under Refunds.';

class ReportTimeline extends StatelessWidget {
  final String status;
  final String sentAt;
  final DateTime? respondedAt;

  const ReportTimeline({
    super.key,
    required this.status,
    required this.sentAt,
    this.respondedAt,
  });

  @override
  Widget build(BuildContext context) {
    final color = reportStatusStyle(status).color;
    final steps = reportTimelineSteps(
      status: status,
      sentAt: sentAt,
      respondedAt: respondedAt,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final step in steps)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Row(
              children: [
                Icon(
                  step.done ? Icons.check_circle : Icons.radio_button_unchecked,
                  size: 16,
                  color: step.done ? color : Colors.black26,
                ),
                const SizedBox(width: 8),
                Text(
                  step.label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: step.done ? FontWeight.w700 : FontWeight.w400,
                    color: step.done ? Colors.black87 : Colors.black45,
                  ),
                ),
                if (step.when != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      step.when!,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.black54,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (status == 'Resolved' || status == 'Rejected')
          const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text(
              reportNotRefundNote,
              style: TextStyle(fontSize: 11, color: Colors.black54),
            ),
          ),
      ],
    );
  }
}
