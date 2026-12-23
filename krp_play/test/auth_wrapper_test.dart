// The signed-in screen must survive opening its menu, a window or a page.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:krp_play/main.dart';
import 'package:krp_play/screens/admin/admin_dashboard.dart';
import 'package:krp_play/screens/facility_info_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _user = '00000000-0000-0000-0000-000000000001';
var _role = 'student';

String _session() {
  String part(Object o) =>
      base64Url.encode(utf8.encode(jsonEncode(o))).replaceAll('=', '');
  final expires =
      DateTime.now().add(const Duration(days: 1)).millisecondsSinceEpoch ~/
      1000;
  final token =
      '${part({'alg': 'HS256', 'typ': 'JWT'})}.'
      '${part({'sub': _user, 'exp': expires})}.${part('x')}';
  return jsonEncode({
    'access_token': token,
    'refresh_token': 'r',
    'token_type': 'bearer',
    'expires_in': 86400,
    'expires_at': expires,
    'user': {
      'id': _user,
      'aud': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
      'app_metadata': <String, dynamic>{},
      'user_metadata': <String, dynamic>{},
    },
  });
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    await Supabase.initialize(
      url: 'http://127.0.0.1:9',
      publishableKey: 'test',
      authOptions: const FlutterAuthClientOptions(
        autoRefreshToken: false,
        detectSessionInUri: false,
      ),
      httpClient: MockClient((request) async {
        final profile = request.url.path.endsWith('/profiles');
        return http.Response(
          jsonEncode([
            if (profile) {'id': _user, 'role': _role, 'full_name': 'Ali'},
          ]),
          200,
          headers: {'content-type': 'application/json'},
          request: request,
        );
      }),
    );
  });

  tearDownAll(() async {
    await Supabase.instance.dispose();
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 300));
    }
  }

  testWidgets('opening the menu keeps the student and admin screens', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final auth = Supabase.instance.client.auth;
    await tester.runAsync(() => auth.recoverSession(_session()));
    await tester.pumpWidget(const KrpPlayApp());
    await settle(tester);

    final student = tester.state(find.byType(FacilityInfoScreen));
    await tester.tap(find.byIcon(Icons.menu));
    await settle(tester);
    expect(find.text('Log out').hitTestable(), findsOneWidget);
    expect(tester.state(find.byType(FacilityInfoScreen)), same(student));

    // The same window is then used by an admin.
    await tester.runAsync(() => auth.signOut(scope: SignOutScope.local));
    await settle(tester);
    _role = 'admin';
    await tester.runAsync(() => auth.recoverSession(_session()));
    await settle(tester);
    final admin = tester.state(find.byType(AdminHomeScreen));
    await tester.tap(find.byTooltip('Admin shortcuts'));
    await settle(tester);
    expect(find.text('Refund requests'), findsOneWidget);
    expect(tester.state(find.byType(AdminHomeScreen)), same(admin));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 1)); // let connection timers end
  });
}
