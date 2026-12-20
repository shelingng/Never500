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
