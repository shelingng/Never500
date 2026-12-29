// SCRUM-65: the main student screens fit a small phone, a normal phone and a
// desktop without overflow (the yellow-black stripe) or other layout errors.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:krp_play/screens/facilities_screen.dart';
import 'package:krp_play/widgets/booking_history.dart';
import 'package:krp_play/widgets/krp_theme.dart';
import 'package:krp_play/widgets/refund_card.dart';
import 'package:krp_play/widgets/student_refund_list.dart';

import 'booking_history_test.dart' as h;
import 'support/checkout_fake.dart';

/// Small phone, normal phone (QA plan), desktop (QA plan).
const sizes = {
  'small phone 320x640': Size(320, 640),
  'phone 390x844': Size(390, 844),
  'desktop 1366x768': Size(1366, 768),
};

/// Button text sets its own style, so give it Roboto too (the web default).
ButtonStyle pill({required bool filled}) =>
    krpPillButton(filled: filled).copyWith(
      textStyle: const WidgetStatePropertyAll(
        TextStyle(
          fontFamily: 'Roboto',
          fontSize: 15,
          fontWeight: FontWeight.w600,
        ),
      ),
    );

ThemeData get appTheme => ThemeData(
  useMaterial3: true,
  fontFamily: 'Roboto',
  filledButtonTheme: FilledButtonThemeData(style: pill(filled: true)),
  elevatedButtonTheme: ElevatedButtonThemeData(style: pill(filled: true)),
  outlinedButtonTheme: OutlinedButtonThemeData(style: pill(filled: false)),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      textStyle: const TextStyle(fontFamily: 'Roboto'),
    ),
  ),
);

const preferences = MethodChannel('plugins.flutter.io/shared_preferences');

/// The test font draws every letter as a wide square, which overstates
/// overflow. Load the real Roboto that Flutter ships, when it can be found.
Future<void> loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  if (root == null) return;
  final dir = '$root/bin/cache/artifacts/material_fonts';
  final loader = FontLoader('Roboto');
  for (final f in ['regular', 'medium', 'bold']) {
    final file = File('$dir/roboto-$f.ttf');
    if (!file.existsSync()) return;
    final bytes = file.readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}

void useSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Layout errors, with the widget that caused them.
final errors = <String>[];

void catchLayoutErrors() {
  errors.clear();
  final original = FlutterError.onError!;
  FlutterError.onError = (details) {
    final text = details.toString();
    final cause = RegExp(r'lib[\\/][^ ]+\.dart:\d+').firstMatch(text);
    errors.add('${details.exceptionAsString()} (${cause?.group(0) ?? '?'})');
    original(details);
  };
  addTearDown(() => FlutterError.onError = original);
}

/// Fails on any layout error, e.g. "A RenderFlex overflowed by 16 pixels".
void expectNoLayoutErrors(WidgetTester tester, String where) {
  tester.takeException();
  final found = [...errors];
  errors.clear();
  expect(found, isEmpty, reason: '$where:\n${found.join('\n')}');
}

void main() {
  setUpAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(preferences, (call) async {
          if (call.method == 'getAll') return <String, Object>{};
          return true;
        });
    await loadRoboto();
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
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

  for (final entry in sizes.entries) {
    final name = entry.key;

    checkoutTestWidgets('booking steps fit the $name', (tester) async {
      useSize(tester, entry.value);
      catchLayoutErrors();
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme,
          home: FacilitiesScreen(
            category: 'krp',
            email: 'test@example.com',
            bookingService: CheckoutFake(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectNoLayoutErrors(tester, 'step 1');
      await tapText(tester, 'Badminton');
      expectNoLayoutErrors(tester, 'step 2');
      await tapText(tester, 'Add to cart');
      await tapText(tester, 'View order');
      expectNoLayoutErrors(tester, 'step 3');
      await tapText(tester, 'Checkout · RM6.00');
      expectNoLayoutErrors(tester, 'step 4');
      await tapText(tester, 'Pay Now');
      expectNoLayoutErrors(tester, 'waiting for payment');
    });

    testWidgets('My Bookings fits the $name', (tester) async {
      useSize(tester, entry.value);
      catchLayoutErrors();
      final orders = [
        h.order(
          h.row(status: 'pending_payment', deadline: '2026-11-24T07:05:00Z'),
        ),
        h.order(h.row(starts: ['17:00:00', '18:00:00'])),
        h.order(h.row(status: 'cancelled_by_management', date: '2026-11-26')),
        h.order(h.row(status: 'expired', date: '2026-11-20')),
      ];
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: BookingHistoryView(
                service: h.HistoryFake(() => orders),
                clock: () => h.now,
                openUrl: (_) async => true,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final tab in ['Upcoming', 'Pending payment', 'Past', 'Cancelled']) {
        await tester.tap(find.text(tab).first);
        await tester.pumpAndSettle();
        expectNoLayoutErrors(tester, 'tab $tab');
      }
    });

    testWidgets('Refund status fits the $name', (tester) async {
      useSize(tester, entry.value);
      catchLayoutErrors();
      RefundCard card(String status, {bool viaHitpay = false}) => RefundCard(
        reference: 'RF-SESSION-fbbacf77-d424-49c9-842a-0123456789ab',
        amount: 12,
        status: status,
        facility: 'Badminton Court 1',
        session: 'Wed, 25 Nov 2026 · 9:00 PM - 10:00 PM',
        reason: 'Facility closure (Maintenance)',
        failureReason: status == 'failed'
            ? 'HitPay could not send this refund.'
            : '',
        viaHitpay: viaHitpay,
        completedAt: status == 'refunded' ? DateTime.utc(2026, 11, 25) : null,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: appTheme,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: StudentRefundList(
                refunds: [
                  card('awaiting_action', viaHitpay: true),
                  card('failed'),
                  card('refunded', viaHitpay: true),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectNoLayoutErrors(tester, 'refund list');
      await tester.tap(find.text('Refunded').first);
      await tester.pumpAndSettle();
      expectNoLayoutErrors(tester, 'Refunded box');
    });
  }

  checkoutTestWidgets('a sport can be chosen with the keyboard only', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme,
        home: FacilitiesScreen(
          category: 'krp',
          email: 'test@example.com',
          bookingService: CheckoutFake(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    var reached = false;
    for (var i = 0; i < 25 && !reached; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      reached =
          focused != null &&
          find
              .descendant(
                of: find.byWidget(focused.widget),
                matching: find.text('Badminton'),
              )
              .evaluate()
              .isNotEmpty;
    }
    expect(reached, isTrue, reason: 'Tab never reached the Badminton card');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.textContaining('STEP 2'), findsOneWidget);
  });

  // The facility, report and proof photo dialogs share this layout: a title,
  // a zoomable photo sized from the screen height, and a Close button.
  for (final entry in {
    ...sizes,
    'phone sideways 844x390': const Size(844, 390),
  }.entries) {
    for (final share in [0.55, 0.6]) {
      testWidgets('photo dialog (${share * 100}% high) fits the ${entry.key}', (
        tester,
      ) async {
        useSize(tester, entry.value);
        catchLayoutErrors();
        await tester.pumpWidget(
          MaterialApp(
            theme: appTheme,
            home: Builder(
              builder: (context) => TextButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => photoDialog(dialogContext, share),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expectNoLayoutErrors(tester, 'photo dialog');
        expect(find.text('Close'), findsOneWidget);
        // Enter closes it, like the app's photo dialogs.
        await tester.sendKeyEvent(LogicalKeyboardKey.enter);
        await tester.pumpAndSettle();
        expect(find.text('Close'), findsNothing);
      });
    }
  }
}

/// Same structure as the app's photo dialogs, with a big landscape photo.
Widget photoDialog(BuildContext context, double share) => AlertDialog(
  title: const Text(
    'court-photo-from-a-phone-camera-2026.jpg',
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
  ),
  content: SizedBox(
    width: 640,
    height: MediaQuery.sizeOf(context).height * share,
    child: InteractiveViewer(
      child: const Center(
        child: FittedBox(
          child: SizedBox(
            width: 4000,
            height: 3000,
            child: ColoredBox(color: Colors.grey),
          ),
        ),
      ),
    ),
  ),
  actions: [
    TextButton(
      autofocus: true,
      onPressed: () => Navigator.pop(context),
      child: const Text('Close'),
    ),
  ],
);
