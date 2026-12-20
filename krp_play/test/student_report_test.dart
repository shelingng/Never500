// SCRUM-56: server refusals become clear messages.
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/student_report.dart';

void main() {
  test('booking that is not yours', () {
    expect(
      reportSubmitError(Exception('REPORT_BOOKING_NOT_OWNED')),
      contains('your own bookings'),
    );
  });

  test('server content checks', () {
    expect(reportSubmitError(Exception('REPORT_TITLE_INVALID')), contains('3 to 120'));
    expect(reportSubmitError(Exception('REPORT_DESCRIPTION_INVALID')), contains('10 to 2000'));
    expect(reportSubmitError(Exception('REPORT_CATEGORY_INVALID')), contains('category'));
  });

  test('no connection', () {
    expect(
      reportSubmitError(Exception('ClientException: Failed to fetch')),
      contains('No connection'),
    );
  });

  test('raw database text is never shown', () {
    expect(
      reportSubmitError(Exception('PostgrestException(message: secret detail)')),
      isNot(contains('secret')),
    );
  });
}
