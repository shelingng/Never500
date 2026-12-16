import 'package:supabase_flutter/supabase_flutter.dart';

// SCRUM-51: preview and close facility sessions. The rules are enforced by
// database/closure_preview.sql; this file only talks to it.

/// One booked session that closing would cancel.
class AffectedSession {
  final String itemId;
  final String bookingId;
  final String reference;
  final String student;
  final String startTime; // database time, KL wall clock
  final num refund;

  const AffectedSession({
    required this.itemId,
    required this.bookingId,
    required this.reference,
    required this.student,
    required this.startTime,
    required this.refund,
  });

  factory AffectedSession.fromRow(Map<String, dynamic> row) {
    final who = [
      row['student_name'],
      row['matric_number'],
    ].map((v) => (v ?? '').toString().trim()).where((v) => v.isNotEmpty);
    return AffectedSession(
      itemId: row['item_id'].toString(),
      bookingId: row['booking_id'].toString(),
      reference: (row['booking_reference'] ?? '').toString(),
      student: who.isEmpty ? 'Unknown student' : who.join(' · '),
      startTime: row['start_time'].toString(),
      refund: num.tryParse('${row['refund_amount']}') ?? 0,
    );
  }
}

class ClosurePreview {
  final List<AffectedSession> affected;
  final num refundTotal;

  /// Sessions someone is paying for right now. Closing has to wait.
  final int pendingHolds;

  const ClosurePreview({
    required this.affected,
    required this.refundTotal,
    this.pendingHolds = 0,
  });

  factory ClosurePreview.fromRow(Map<String, dynamic> row) => ClosurePreview(
    affected: [
      for (final a in (row['affected'] as List? ?? const []))
        AffectedSession.fromRow(Map<String, dynamic>.from(a as Map)),
    ],
    refundTotal: num.tryParse('${row['refund_total']}') ?? 0,
    pendingHolds: int.tryParse('${row['pending_holds']}') ?? 0,
  );

  int get bookings => {for (final a in affected) a.bookingId}.length;
}

class ClosureService {
  final String facilityId;
  final String date; // yyyy-MM-dd
  final List<String> startTimes; // HH:mm:ss

  const ClosureService({
    required this.facilityId,
    required this.date,
    required this.startTimes,
  });

  Map<String, dynamic> get _sessions => {
    'p_facility_id': facilityId,
    'p_date': date,
    'p_start_times': startTimes,
  };

  Future<ClosurePreview> preview() async {
    final row = await Supabase.instance.client.rpc(
      'preview_session_closure',
      params: _sessions,
    );
    return ClosurePreview.fromRow(Map<String, dynamic>.from(row as Map));
  }

  /// Returns the number of refunds created. Fails with
  /// `CLOSURE_PREVIEW_CHANGED` if the bookings are no longer those in [seen].
  Future<int> close(String reason, ClosurePreview seen) async {
    final row = await Supabase.instance.client.rpc(
      'close_previewed_sessions',
      params: {
        ..._sessions,
        'p_reason': reason,
        'p_seen_item_ids': [for (final a in seen.affected) a.itemId],
      },
    );
    return int.tryParse('${(row as Map)['refunds_created']}') ?? 0;
  }

  static bool isPreviewChanged(Object error) =>
      error.toString().contains('CLOSURE_PREVIEW_CHANGED');

  static String errorMessage(Object error) {
    if (error is PostgrestException && error.code == 'PGRST202') {
      return 'The closure preview is not set up yet. Run database/closure_preview.sql in Supabase.';
    }
    const messages = {
      'Admin access required': 'Only an administrator can close sessions.',
      'ACTIVE_PAYMENT_HOLD':
          'Someone is paying for one of these sessions. Try again in 10 minutes.',
      'INVALID_OR_ENDED_SESSION': 'One of these sessions has already ended.',
      'EXISTING_WHOLE_ORDER_REFUND_REQUIRES_REVIEW':
          'One of these bookings already has a refund. Check Refund Management first.',
      'LEGACY_BOOKING_REQUIRES_REVIEW':
          'One of these sessions has an old booking that must be checked by hand.',
      'SETTLED_PAYMENT_REQUIRED':
          'One of these bookings has no payment record. Check Reservations first.',
      'REFUND_WOULD_EXCEED_ORDER_TOTAL':
          'The refund would be more than the student paid. Check Refund Management first.',
    };
    final text = error.toString();
    for (final entry in messages.entries) {
      if (text.contains(entry.key)) return entry.value;
    }
    return 'Something went wrong. Check your connection and try again.';
  }
}
