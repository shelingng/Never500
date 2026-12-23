import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/services/booking_service.dart';
import 'package:krp_play/widgets/profile_parts.dart';

void main() {
  testWidgets('profile details card fits a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    var loggedOut = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(18),
            children: [
              ProfileDetailsCard(
                title: 'Personal details',
                badge: const Chip(label: Text('Full access')),
                children: const [
                  ProfileDetailRow(
                    icon: Icons.email_outlined,
                    label: 'Official email',
                    value: 'a.very.long.admin.email.address@krp.utm.my',
                  ),
                  ProfileDetailRow(
                    icon: Icons.badge_outlined,
                    label: 'Staff ID',
                    value: '',
                    last: true,
                  ),
                ],
              ),
              ProfileLogoutButton(onPressed: () => loggedOut = true),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull); // no overflow stripes
    expect(find.text('Not provided'), findsOneWidget);
    await tester.tap(find.text('Log out'));
    expect(loggedOut, isTrue);
  });

  test('an unpaid booking can be cancelled, a paid one cannot', () {
    String? why(Map<String, dynamic> s) => BookingService.cancelBlockReason(s);
    expect(why({'bookingStatus': 'pending_payment', 'outcome': null}), isNull);
    expect(why({'bookingStatus': 'pending_payment', 'outcome': 'pending'}), isNull);
    expect(why({'bookingStatus': 'confirmed'}), contains('already paid'));
    expect(why({'outcome': 'refund_required'}), contains('refund'));
    expect(why({'outcome': 'amount_mismatch'}), contains('contact KRP'));
  });
}
