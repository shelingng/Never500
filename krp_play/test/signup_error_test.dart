// SCRUM-37: sign-up must not touch a closed screen, and the original error
// must reach the developer log without personal details.
import 'dart:async';

import 'package:flutter/foundation.dart' show DebugPrintCallback;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/screens/login_screen.dart';
import 'package:krp_play/services/auth_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class AuthFake extends AuthService {
  final result = Completer<void>();
  int signUps = 0;

  @override
  signUp({
    required String email,
    required String password,
    required String fullName,
    required String matricNumber,
    required String contactNumber,
    required String studentCategory,
  }) {
    signUps++;
    return result.future;
  }
}

Future<void> submitSignUp(WidgetTester tester, AuthFake fake) async {
  tester.view.physicalSize = const Size(1000, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: AuthScreen(authService: fake)));
  await tester.tap(find.text('New user? Create an account'));
  await tester.pumpAndSettle();
  for (final entry in {
    'Full name': 'Test Student',
    'Contact number': '0100000000',
    'Matric number': 'TEST001',
    'Email address': 'student@example.com',
    'Password': 'test-pass-1',
    'Confirm password': 'test-pass-1',
  }.entries) {
    await tester.enterText(
      find.widgetWithText(TextFormField, entry.key),
      entry.value,
    );
  }
  await tester.tap(find.byType(Checkbox));
  await tester.pump();
  await tester.tap(find.text('Create account'));
  await tester.pump();
  expect(fake.signUps, 1);
}

void main() {
  late List<String> logs;
  late DebugPrintCallback originalPrint;
  setUp(() {
    logs = [];
    originalPrint = debugPrint;
  });

  /// Widget tests must restore debugPrint before they finish.
  Future<void> captureLogs(Future<void> Function() body) async {
    debugPrint = (message, {wrapWidth}) => logs.add(message ?? '');
    try {
      await body();
    } finally {
      debugPrint = originalPrint;
    }
  }

  const profileError = PostgrestException(
    message: 'Key (email)=(student@example.com) already exists',
    code: '23505',
  );

  testWidgets('success after the screen closes does not call setState', (
    tester,
  ) async {
    final fake = AuthFake();
    await submitSignUp(tester, fake);
    await tester.pumpWidget(const SizedBox());
    fake.result.complete();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('failure after the screen closes is still logged', (
    tester,
  ) async {
    final fake = AuthFake();
    await submitSignUp(tester, fake);
    await tester.pumpWidget(const SizedBox());
    await captureLogs(() async {
      fake.result.completeError(profileError);
      await tester.pumpAndSettle();
    });
    expect(tester.takeException(), isNull);
    expect(logs, ['Sign-up failed: PostgrestException(code: 23505)']);
  });

  testWidgets('profile failure is explained and the student can retry', (
    tester,
  ) async {
    final fake = AuthFake();
    await submitSignUp(tester, fake);
    await captureLogs(() async {
      fake.result.completeError(profileError);
      await tester.pumpAndSettle();
    });
    expect(find.textContaining('already in use'), findsOneWidget);
    expect(find.textContaining('student@example.com)'), findsNothing);
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNotNull);
  });

  testWidgets('successful sign-up shows confirmation', (tester) async {
    final fake = AuthFake();
    await submitSignUp(tester, fake);
    fake.result.complete();
    await tester.pumpAndSettle();
    expect(find.text('Account ready! You are now signed in.'), findsOneWidget);
  });

  test('log summary keeps the code but never personal details', () {
    expect(
      AuthService.logSummary(
        const AuthException(
          'student@example.com is registered',
          statusCode: '422',
          code: 'user_already_exists',
        ),
      ),
      'AuthException(code: user_already_exists, status: 422)',
    );
    for (final error in [profileError, Exception('student@example.com')]) {
      expect(AuthService.logSummary(error), isNot(contains('student@')));
    }
  });
}
