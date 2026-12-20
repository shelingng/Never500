import 'dart:math';

// SCRUM-56: a clear message when a report cannot be sent. The server checks
// every report (database/report_submit.sql); raw database text is never shown.
String reportSubmitError(Object error) {
  final text = error.toString();
  if (text.contains('REPORT_BOOKING_NOT_OWNED') ||
      text.contains('row-level security')) {
    return 'That booking cannot be linked to your report. '
        'Choose one of your own bookings.';
  }
  if (text.contains('REPORT_TITLE_INVALID')) {
    return 'The title must be 3 to 120 characters.';
  }
  if (text.contains('REPORT_DESCRIPTION_INVALID')) {
    return 'The description must be 10 to 2000 characters.';
  }
  if (text.contains('REPORT_CATEGORY_INVALID')) {
    return 'Please choose a report category.';
  }
  if (text.contains('SocketException') ||
      text.contains('ClientException') ||
      text.contains('Failed to fetch')) {
    return 'No connection. Your report was not sent. Please try again.';
  }
  return 'Your report could not be sent. Please try again.';
}

// ---------------------------------------------------------------------------
// SCRUM-57: report photos
// ---------------------------------------------------------------------------

const reportMaxPhotos = 3;
const reportMaxPhotoBytes = 5 * 1024 * 1024;

/// The photo's real type from its first bytes, or null if it is not a
/// JPG or PNG. The file name is never trusted.
String? reportPhotoMime(List<int> bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  const png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
  if (bytes.length >= png.length) {
    for (var i = 0; i < png.length; i++) {
      if (bytes[i] != png[i]) return null;
    }
    return 'image/png';
  }
  return null;
}

/// Why these photos cannot be sent, or null when they are fine.
String? validateReportPhotos(List<List<int>> photos) {
  if (photos.length > reportMaxPhotos) {
    return 'You can attach at most $reportMaxPhotos photos.';
  }
  for (final bytes in photos) {
    if (bytes.isEmpty || bytes.length > reportMaxPhotoBytes) {
      return 'Each photo must be no larger than 5 MB.';
    }
    if (reportPhotoMime(bytes) == null) {
      return 'Only JPG or PNG photos can be attached.';
    }
  }
  return null;
}

/// Where photo [index] of a report is stored. The same index always gives
/// the same path, so a retry never stores a photo twice.
String reportPhotoPath(String userId, String reportId, int index, String mime) =>
    '$userId/$reportId/$index.${mime == 'image/png' ? 'png' : 'jpg'}';

/// The report was saved, but some photos did not upload. Sending again with
/// the same request id retries only the missing photos.
class ReportPhotosIncomplete implements Exception {
  final String reportId;
  final String reference;
  final int failed;
  final int total;

  const ReportPhotosIncomplete({
    required this.reportId,
    required this.reference,
    required this.failed,
    required this.total,
  });

  String get message =>
      'Report $reference was saved, but $failed of $total '
      'photo${total == 1 ? '' : 's'} did not upload. Tap Submit again to '
      'retry the photos. No second report will be made.';

  @override
  String toString() => message;
}

/// A new random id for one report draft (UUID version 4).
String newReportRequestId([Random? random]) {
  final r = random ?? Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0F) | 0x40;
  b[8] = (b[8] & 0x3F) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

/// SCRUM-57: true when the database has no `client_request_id` column yet
/// (database/report_photos.sql not run). Reports are then sent as before,
/// without the retry id, instead of failing.
bool isMissingRequestIdColumn(Object error) {
  final text = error.toString();
  return text.contains('client_request_id') &&
      (text.contains('42703') || // column does not exist
          text.contains('PGRST204') || // column not in the API schema
          text.toLowerCase().contains('does not exist') ||
          text.toLowerCase().contains('could not find'));
}
