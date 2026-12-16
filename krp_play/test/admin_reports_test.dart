// SCRUM-75: admin report review, private photos and saved responses.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/admin/user_reports.dart';
import 'package:krp_play/screens/profile_screen.dart';
import 'package:krp_play/services/admin_reports_source.dart';
import 'package:krp_play/services/admin_reservations_source.dart';
import 'package:krp_play/services/booking_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Map<String, dynamic> report({
  String status = 'submitted',
  String? response,
  String? reviewedAt,
  List<Map<String, dynamic>>? attachments = const [],
}) => {
  'id': 'r1',
  'report_reference': 'REP-1',
  'user_id': 'u1',
  'related_booking_id': 'b1',
  'category': 'facility_problem',
  'subject': 'Broken net',
  'description': 'The net is torn.',
  'status': status,
  'admin_response': response,
  'reviewed_at': reviewedAt,
  'created_at': '2026-12-10T04:00:00Z',
  'profile': {'full_name': 'Test Student', 'matric_number': 'A24-1'},
  'booking': {
    'facility_name': 'Old column',
    'booking_items': [
      {
        'time_slots': {
          'facilities': {'name': 'Badminton Court 1'},
        },
      },
    ],
  },
  'attachments': attachments,
};

class ReportsFake implements AdminReportsSource {
  ReportsFake(this.rows);
  List<Map<String, dynamic>> rows;
  Object? loadError, reviewError;
  final reviews = <List<String?>>[];
  final photoPaths = <String>[];
  Completer<void>? pending;

  @override
  Future<List<Map<String, dynamic>>> loadAll() async {
    if (loadError != null) throw loadError!;
    return rows;
  }

  @override
  Future<String> photoUrl(String storagePath) async {
    photoPaths.add(storagePath);
    throw StateError('no access');
  }

  @override
  Future<void> review({
    required String reportId,
    required String status,
    required String response,
    required String? seenReviewedAt,
  }) async {
    reviews.add([reportId, status, response, seenReviewedAt]);
    await pending?.future;
    if (reviewError != null) throw reviewError!;
    rows = [report(status: status, response: response, reviewedAt: 't2')];
  }
}

class StudentFake extends BookingService {
  @override
  Future<List<dynamic>> getUserReports() async => [
    report(status: 'resolved', response: 'Net replaced on Monday.'),
  ];
}

Future<void> open(WidgetTester tester, ReportsFake fake) async {
  tester.view.physicalSize = const Size(1400, 1200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(home: Scaffold(body: AdminReportsTab(source: fake))),
  );
  await tester.pumpAndSettle();
}

Future<void> tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.tap(find.text(text).last);
  await tester.pumpAndSettle();
}

Future<void> choose(WidgetTester tester, String from, String to) async {
  await tester.tap(
    find.descendant(of: find.byType(AlertDialog), matching: find.text(from)),
  );
  await tester.pumpAndSettle();
  await tap(tester, to);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('status choices follow submitted, under review, final', () {
    expect(nextReportStatuses('Submitted'), ['Under Review']);
    expect(nextReportStatuses('Under Review'), [
      'Under Review',
      'Resolved',
      'Rejected',
    ]);
    expect(nextReportStatuses('Resolved'), isEmpty);
    expect(nextReportStatuses('Rejected'), isEmpty);
  });

  test('database errors become safe messages', () {
    String message(Object e) => ReportReviewException.from(e).message;
    expect(
      message(const PostgrestException(message: 'REPORT_CHANGED')),
      contains('Another admin'),
    );
    expect(
      message(const PostgrestException(message: 'x', code: 'PGRST202')),
      contains('report_review.sql'),
    );
    expect(
      message(const PostgrestException(message: 'secret table detail')),
      isNot(contains('secret')),
    );
  });

  test('web addresses are never opened as report photos', () {
    expect(
      () => SupabaseAdminReportsSource().photoUrl('https://evil.example/p.jpg'),
      throwsFormatException,
    );
  });

  testWidgets('shows the report, then saves a review with what was seen', (
    tester,
  ) async {
    final fake = ReportsFake([report()]);
    await open(tester, fake);
    expect(find.text('Broken net'), findsOneWidget);
    expect(find.text('Test Student · A24-1'), findsOneWidget);
    expect(find.text('Badminton Court 1'), findsOneWidget);

    await tap(tester, 'View / Update');
    await tester.enterText(find.byType(TextField).last, ' Checking it ');
    await tap(tester, 'Save');
    expect(fake.reviews, [
      ['r1', 'Under Review', 'Checking it', null],
    ]);
    expect(find.text('Report updated to Under Review.'), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('closing a report needs a response', (tester) async {
    final fake = ReportsFake([
      report(status: 'under_review', reviewedAt: 't1'),
    ]);
    await open(tester, fake);
    await tap(tester, 'View / Update');
    await choose(tester, 'Under Review', 'Resolved');
    await tap(tester, 'Save');
    expect(fake.reviews, isEmpty);
    expect(find.textContaining('Write a response'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, 'Fixed');
    await tap(tester, 'Save');
    expect(fake.reviews.single, ['r1', 'Resolved', 'Fixed', 't1']);
  });

  testWidgets('a failed save says so and keeps the typed response', (
    tester,
  ) async {
    final fake = ReportsFake([report()])
      ..reviewError = const PostgrestException(message: 'REPORT_CHANGED');
    await open(tester, fake);
    await tap(tester, 'View / Update');
    await tester.enterText(find.byType(TextField).last, 'My answer');
    await tap(tester, 'Save');
    expect(find.textContaining('Another admin'), findsOneWidget);
    expect(find.text('My answer'), findsOneWidget);
    expect(find.textContaining('Report updated'), findsNothing);
  });

  testWidgets('double click saves once', (tester) async {
    final fake = ReportsFake([report()])..pending = Completer<void>();
    await open(tester, fake);
    await tap(tester, 'View / Update');
    await tester.tap(find.text('Save'));
    await tester.pump();
    await tester.tap(find.text('Saving...'));
    await tester.pump();
    expect(fake.reviews, hasLength(1));
    fake.pending!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('a final report is read-only', (tester) async {
    await open(
      tester,
      ReportsFake([report(status: 'resolved', response: 'Done')]),
    );
    await tap(tester, 'View / Update');
    expect(find.text('Status: Resolved (final)'), findsOneWidget);
    expect(find.text('Response: Done'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    await tap(tester, 'Close');
  });

  testWidgets('photos that fail are shown as failed, not hidden', (
    tester,
  ) async {
    final fake = ReportsFake([
      report(
        attachments: [
          {'storage_path': 'u1/r1/1.jpg', 'file_name': 'net.jpg'},
        ],
      ),
    ]);
    await open(tester, fake);
    expect(find.text('1 photo(s) attached'), findsOneWidget);
    expect(fake.photoPaths, isEmpty, reason: 'links are made only on open');
    await tap(tester, 'View / Update');
    expect(fake.photoPaths, ['u1/r1/1.jpg']);
    expect(find.text('Photo unavailable'), findsOneWidget);
    await tap(tester, 'Cancel');

    fake.rows = [report(attachments: null)];
    await tester.tap(find.byTooltip('Refresh reports'));
    await tester.pumpAndSettle();
    await tap(tester, 'View / Update');
    expect(find.textContaining('Photos could not be loaded'), findsOneWidget);
    await tap(tester, 'Cancel');
  });

  testWidgets('access denied and load errors are not shown as empty', (
    tester,
  ) async {
    final fake = ReportsFake([report()])..loadError = const AdminAccessDenied();
    await open(tester, fake);
    expect(find.textContaining('Administrator access'), findsOneWidget);
    expect(find.textContaining('No reports match'), findsNothing);
    fake.loadError = StateError('offline');
    await tap(tester, 'Try again');
    expect(find.textContaining('could not be loaded'), findsOneWidget);
    fake.loadError = null;
    await tap(tester, 'Try again');
    expect(find.text('Broken net'), findsOneWidget);
  });

  group('student', () {
    const prefs = MethodChannel('plugins.flutter.io/shared_preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUpAll(() async {
      messenger.setMockMethodCallHandler(
        prefs,
        (call) async => call.method == 'getAll' ? <String, Object>{} : true,
      );
      // No real project is used.
      await Supabase.initialize(
        url: 'https://example.supabase.co',
        publishableKey: 'test-publishable-key',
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
      messenger.setMockMethodCallHandler(prefs, null);
    });

    testWidgets('sees the saved status and response', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ProfileScreen(
              email: 'student@example.com',
              initialTab: 3,
              navigationSection: true,
              bookingService: StudentFake(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Resolved'), findsOneWidget);
      expect(find.text('Admin response'), findsOneWidget);
      expect(find.text('Net replaced on Monday.'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
