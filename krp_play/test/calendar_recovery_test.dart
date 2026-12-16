// SCRUM-14 / SCRUM-81: the calendar recovers by itself after a reconnect.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/facilities_screen.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'support/checkout_fake.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const preferences = MethodChannel('plugins.flutter.io/shared_preferences');
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(preferences, (call) async {
          if (call.method == 'getAll') return <String, Object>{};
          return true;
        });
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      anonKey: 'test-publishable-key',
      debug: false,
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
        localStorage: EmptyLocalStorage(),
      ),
    );
  });
  tearDownAll(() async {
    await Supabase.instance.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(preferences, null);
  });

  checkoutTestWidgets('calendar blocks while offline, then recovers', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final fake = CheckoutFake()..availabilityFails = true;
    await tester.pumpWidget(
      MaterialApp(
        home: FacilitiesScreen(
          category: 'krp',
          email: 'test@example.com',
          bookingService: fake,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tapText(tester, 'Badminton');

    const error = 'Availability could not be loaded. Please retry.';
    VoidCallback? addToCart() => tester
        .widget<ElevatedButton>(
          find.widgetWithText(ElevatedButton, 'Add to cart'),
        )
        .onPressed;
    expect(find.text(error), findsOneWidget);
    expect(addToCart(), isNull);

    fake.availabilityFails = false;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(find.text(error), findsNothing);
    expect(addToCart(), isNotNull);
  });
}
