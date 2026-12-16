import 'package:supabase_flutter/supabase_flutter.dart';

import 'admin_reservations_source.dart'
    show AdminAccessDenied, readReservationPages;

// SCRUM-75: reads student reports and saves admin reviews. The rules (who may
// review, allowed status changes, reviewer and time) are enforced by
// review_report() in database/report_review.sql; this file only talks to it.

/// Statuses an admin may save from [status]. Empty when the report is final.
List<String> nextReportStatuses(String status) => switch (status) {
  'Submitted' => const ['Under Review'],
  'Under Review' => const ['Under Review', 'Resolved', 'Rejected'],
  _ => const [],
};

/// A review that was not saved, with a message that is safe to show.
class ReportReviewException implements Exception {
  final String message;
  const ReportReviewException(this.message);

  factory ReportReviewException.from(Object error) {
    if (error is ReportReviewException) return error;
    if (error is PostgrestException) {
      if (error.code == 'PGRST202') {
        return const ReportReviewException(
          'Report review is not set up yet. Run database/report_review.sql in Supabase.',
        );
      }
      const messages = {
        'REPORT_ACCESS_DENIED':
            'Administrator access is required to update reports.',
        'REPORT_NOT_FOUND': 'This report no longer exists.',
        'REPORT_CHANGED':
            'Another admin updated this report. Close it and open it again to see the latest version.',
        'REPORT_INVALID_TRANSITION': 'This status change is not allowed.',
        'REPORT_RESPONSE_REQUIRED':
            'Write a response for the student before closing the report.',
        'REPORT_RESPONSE_TOO_LONG':
            'The response is too long (2000 characters maximum).',
      };
      for (final entry in messages.entries) {
        if (error.message.contains(entry.key)) {
          return ReportReviewException(entry.value);
        }
      }
    }
    return const ReportReviewException(
      'The review was not saved. Check your connection and try again.',
    );
  }

  @override
  String toString() => message;
}

abstract class AdminReportsSource {
  /// Report rows with `profile`, `booking` and `attachments` added.
  /// `attachments` is null when the photo list could not be loaded.
  Future<List<Map<String, dynamic>>> loadAll();

  /// Short-lived private link for one attachment.
  Future<String> photoUrl(String storagePath);

  Future<void> review({
    required String reportId,
    required String status,
    required String response,
    required String? seenReviewedAt,
  });
}

class SupabaseAdminReportsSource implements AdminReportsSource {
  static const bucket = 'report-attachments';
  static const photoLinkSeconds = 600;

  SupabaseClient get _client => Supabase.instance.client;

  @override
  Future<List<Map<String, dynamic>>> loadAll() async {
    if (_client.auth.currentUser == null ||
        await _client.rpc('is_admin') != true) {
      throw const AdminAccessDenied();
    }
    // Ignore reports added while paging, so pages do not shift.
    String? cutoff;
    return readReservationPages((from, to) async {
      var query = _client.from('reports').select();
      if (cutoff != null) query = query.lte('created_at', cutoff!);
      final page = await query
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(from, to);
      if (cutoff == null && page.isNotEmpty) {
        cutoff = page.first['created_at']?.toString();
      }
      return _withDetails([
        for (final row in page) Map<String, dynamic>.from(row),
      ]);
    });
  }

  Future<List<Map<String, dynamic>>> _withDetails(
    List<Map<String, dynamic>> rows,
  ) async {
    if (rows.isEmpty) return rows;
    Set<String> ids(String column) => {
      for (final r in rows)
        if (r[column] != null) r[column].toString(),
    };
    final results = await Future.wait([
      _lookup('profiles', 'id, full_name, matric_number', 'id', ids('user_id')),
      _lookup(
        'bookings',
        'id, facility_name, checkout_payload, '
            'booking_items(time_slots(facilities(name)))',
        'id',
        ids('related_booking_id'),
      ),
      _lookup(
        'report_attachments',
        'report_id, storage_path, file_name, created_at',
        'report_id',
        ids('id'),
      ),
    ]);
    Map<String, dynamic>? match(List<Map<String, dynamic>>? list, Object? id) =>
        list?.where((r) => r['id'] == id).firstOrNull;
    return [
      for (final r in rows)
        {
          ...r,
          'profile': match(results[0], r['user_id']),
          'booking': match(results[1], r['related_booking_id']),
          'attachments': results[2]
              ?.where((a) => a['report_id'] == r['id'])
              .toList(),
        },
    ];
  }

  /// Extra details must not hide the report itself, so a failure returns null.
  Future<List<Map<String, dynamic>>?> _lookup(
    String table,
    String columns,
    String key,
    Set<String> ids,
  ) async {
    if (ids.isEmpty) return const [];
    try {
      final rows = await _client
          .from(table)
          .select(columns)
          .inFilter(key, ids.toList());
      return [for (final r in rows) Map<String, dynamic>.from(r)];
    } catch (error) {
      // Type only: report data does not belong in logs.
      // ignore: avoid_print
      print('Reports: could not load $table (${error.runtimeType})');
      return null;
    }
  }

  @override
  Future<String> photoUrl(String storagePath) {
    var path = storagePath.trim();
    if (path.startsWith('$bucket/')) path = path.substring(bucket.length + 1);
    // Only files in our private bucket. Never open a web address from the
    // database and never fall back to a public link.
    if (path.isEmpty || path.contains('://')) {
      throw const FormatException('Not a report photo path');
    }
    return _client.storage.from(bucket).createSignedUrl(path, photoLinkSeconds);
  }

  @override
  Future<void> review({
    required String reportId,
    required String status,
    required String response,
    required String? seenReviewedAt,
  }) async {
    try {
      await _client.rpc(
        'review_report',
        params: {
          'p_report_id': reportId,
          'p_new_status': status.toLowerCase().replaceAll(' ', '_'),
          'p_response': response,
          'p_seen_reviewed_at': seenReviewedAt,
        },
      );
    } catch (error) {
      throw ReportReviewException.from(error);
    }
  }
}
