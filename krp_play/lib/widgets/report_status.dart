import 'package:flutter/material.dart';

import '../models/booking_order.dart' show formatKlInstant;

const _ink = Color(0xFF1A332C);
const _muted = Color(0xFF66756D);

/// SCRUM-75: one look for a report status, on the student and admin pages.
({Color color, IconData icon, String hint}) reportStatusStyle(String status) =>
    switch (status) {
      'Resolved' => (
        color: const Color(0xFF237346),
        icon: Icons.check_circle,
        hint: 'KRP has fixed this',
      ),
      'Under Review' => (
        color: const Color(0xFF1D5B96),
        icon: Icons.manage_search,
        hint: 'KRP is checking this',
      ),
      'Rejected' => (
        color: const Color(0xFFB13D35),
        icon: Icons.cancel,
        hint: 'See the reason below',
      ),
      _ => (
        color: const Color(0xFF946000),
        icon: Icons.schedule,
        hint: 'Waiting for KRP',
      ),
    };

/// Full-width strip for the top of a report card. [trailing] replaces the hint.
class ReportStatusBanner extends StatelessWidget {
  final String status;
  final String? trailing;

  const ReportStatusBanner({super.key, required this.status, this.trailing});

  @override
  Widget build(BuildContext context) {
    final style = reportStatusStyle(status);
    return StatusBanner(
      color: style.color,
      icon: style.icon,
      label: status,
      trailing: trailing ?? style.hint,
    );
  }
}

/// Coloured strip with a status on the left and a short text on the right.
class StatusBanner extends StatelessWidget {
  final Color color;
  final IconData icon;
  final String label;
  final String trailing;

  const StatusBanner({
    super.key,
    required this.color,
    required this.icon,
    required this.label,
    required this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: color,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Icon(icon, size: 20, color: Colors.white),
          const SizedBox(width: 8),
          // The reference moves to a second line when the label is long.
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 10,
              children: [
                Text(
                  label,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  trailing,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// One fact about a report: an icon and a short text.
class ReportMetaRow extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color? color;

  const ReportMetaRow(this.icon, this.text, {super.key, this.color});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        Icon(icon, size: 16, color: color ?? _muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: color ?? _ink, fontSize: 13),
          ),
        ),
      ],
    ),
  );
}

/// The admin's saved reply, in full, with the time it was sent.
class AdminReplyBox extends StatelessWidget {
  final String status;
  final String reply;
  final DateTime? repliedAt;

  const AdminReplyBox({
    super.key,
    required this.status,
    required this.reply,
    this.repliedAt,
  });

  @override
  Widget build(BuildContext context) {
    final color = reportStatusStyle(status).color;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        border: Border(left: BorderSide(color: color, width: 4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.support_agent, size: 18, color: color),
              const SizedBox(width: 6),
              Text(
                'Admin response',
                style: TextStyle(
                  color: color,
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            reply,
            style: const TextStyle(color: _ink, fontSize: 15, height: 1.35),
          ),
          if (repliedAt != null) ...[
            const SizedBox(height: 6),
            Text(
              'Replied ${formatKlInstant(repliedAt!)}',
              style: const TextStyle(color: _muted, fontSize: 12),
            ),
          ],
        ],
      ),
    );
  }
}
