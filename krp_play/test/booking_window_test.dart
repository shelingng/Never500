import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/session_selection.dart';

void main() {
  test('students book from tomorrow up to 7 days ahead', () {
    final now = DateTime(2026, 12, 23, 15, 30);
    expect(BookingWindow.first(now), DateTime(2026, 12, 24));
    expect(BookingWindow.last(now), DateTime(2026, 12, 30));
    expect(BookingWindow.allows(DateTime(2026, 12, 23, 21), now), isFalse);
    expect(BookingWindow.allows(DateTime(2026, 12, 24), now), isTrue);
    expect(BookingWindow.allows(DateTime(2026, 12, 30, 22), now), isTrue);
    expect(BookingWindow.allows(DateTime(2026, 12, 31), now), isFalse);
    expect(BookingWindow.clamp(DateTime(2026, 12, 23), now), DateTime(2026, 12, 24));
    expect(BookingWindow.clamp(DateTime(2027, 1, 20), now), DateTime(2026, 12, 30));
    expect(SessionSelection.serverError('INVALID_DATE'), BookingWindow.help);
  });
}
