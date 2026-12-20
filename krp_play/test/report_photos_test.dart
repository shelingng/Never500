// SCRUM-57: photo checks beyond the picker, stable paths and retry ids.
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/student_report.dart';

void main() {
  final jpg = [0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3];
  final png = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1];

  test('photo type comes from the bytes, not the name', () {
    expect(reportPhotoMime(jpg), 'image/jpeg');
    expect(reportPhotoMime(png), 'image/png');
    expect(reportPhotoMime('GIF89a'.codeUnits), isNull);
    expect(reportPhotoMime('<script>'.codeUnits), isNull);
    expect(reportPhotoMime(const []), isNull);
  });

  test('limits: 3 photos, 5 MB each, JPG/PNG only', () {
    expect(validateReportPhotos([jpg, png, jpg]), isNull);
    expect(validateReportPhotos([jpg, png, jpg, png]), contains('at most 3'));
    expect(validateReportPhotos([const []]), contains('5 MB'));
    final big = List<int>.filled(reportMaxPhotoBytes + 1, 0)
      ..setRange(0, 3, [0xFF, 0xD8, 0xFF]);
    expect(validateReportPhotos([big]), contains('5 MB'));
    expect(validateReportPhotos(['GIF89a'.codeUnits]), contains('JPG or PNG'));
  });

  test('the same photo always gets the same path, inside the user folder', () {
    final a = reportPhotoPath('user-1', 'report-1', 0, 'image/png');
    expect(a, 'user-1/report-1/0.png');
    expect(reportPhotoPath('user-1', 'report-1', 0, 'image/png'), a);
    expect(reportPhotoPath('user-1', 'report-1', 2, 'image/jpeg'),
        'user-1/report-1/2.jpg');
  });

  test('request ids are valid, different UUIDs', () {
    final pattern = RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    );
    final ids = {for (var i = 0; i < 50; i++) newReportRequestId()};
    expect(ids, hasLength(50));
    expect(ids.every(pattern.hasMatch), isTrue);
    expect(newReportRequestId(Random(1)), newReportRequestId(Random(1)));
  });

  test('a partial upload explains that no second report is made', () {
    const e = ReportPhotosIncomplete(
      reportId: 'r',
      reference: 'REP-1A2B3C4D',
      failed: 1,
      total: 3,
    );
    expect(e.message, contains('REP-1A2B3C4D was saved'));
    expect(e.message, contains('1 of 3 photos'));
    expect(e.message, contains('No second report'));
  });

  test('a database without the retry-id column is recognised', () {
    expect(
      isMissingRequestIdColumn(
        'PostgrestException(message: column reports.client_request_id does not exist, code: 42703)',
      ),
      isTrue,
    );
    expect(
      isMissingRequestIdColumn(
        "PostgrestException(message: Could not find the 'client_request_id' column of 'reports' in the schema cache, code: PGRST204)",
      ),
      isTrue,
    );
    // Other errors are still shown, never hidden.
    expect(isMissingRequestIdColumn('REPORT_TITLE_INVALID'), isFalse);
    expect(isMissingRequestIdColumn('row-level security'), isFalse);
  });
}
