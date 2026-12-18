import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class StudentPushService {
  StudentPushService._();
  static final StudentPushService instance = StudentPushService._();

  static const _vapidKey = String.fromEnvironment(
    'KRP_VAPID',
    defaultValue:
        'BPJIdl7j0vVBsn1uaDbtTa1xDSdOfrK4B4ZvoZoWBRD4RsLUHn7JvgMlKx1aDj706E6DQHMKaMvgXEXgt0vqrbc',
  );

  StreamSubscription<String>? _refreshSub;
  String? _currentToken;

  bool get _supported =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  SupabaseClient get _db => Supabase.instance.client;

  Future<void> registerForCurrentUser({bool requestPermission = false}) async {
    if (!_supported || Firebase.apps.isEmpty) return;
    final user = _db.auth.currentUser;
    if (user == null) return;

    final messaging = FirebaseMessaging.instance;
    if (requestPermission) {
      final settings = await messaging.requestPermission();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
    }

    final token = await messaging.getToken(vapidKey: kIsWeb ? _vapidKey : null);
    debugPrint('FCM TOKEN: $token');
if (token == null || token.isEmpty) return;
    if (token == null || token.isEmpty) return;

    await _syncToken(token);

    await _refreshSub?.cancel();
    _refreshSub = messaging.onTokenRefresh.listen((newToken) async {
      try {
        await _syncToken(newToken);
      } catch (e) {debugPrint('[KRP student push] failed: $e');}
    });
  }

  Future<void> _syncToken(String token) async {
    final previous = _currentToken;
    await _db.rpc('admin19_device', params: {'t': token, 'enabled': true});
    _currentToken = token;
    if (previous != null && previous != token) {
      await _db.rpc('admin19_device', params: {'t': previous, 'enabled': false});
    }
  }

  Future<void> unregisterOnLogout() async {
    await _refreshSub?.cancel();
    _refreshSub = null;
    final token = _currentToken;
    _currentToken = null;
    if (token == null || !_supported) return;
    try {
      await _db
          .rpc('admin19_device', params: {'t': token, 'enabled': false})
          .timeout(const Duration(seconds: 3));
    } catch (_) {}
  }
}