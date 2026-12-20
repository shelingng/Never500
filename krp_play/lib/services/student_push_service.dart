import 'dart:async';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'push_registration_queue.dart';

/// Shared device registration for both student and administrator.
class StudentPushService {
  StudentPushService._();
  static final StudentPushService instance = StudentPushService._();

  static const _vapidKey = String.fromEnvironment(
    'KRP_VAPID',
    defaultValue:
        'BPJIdl7j0vVBsn1uaDbtTa1xDSdOfrK4B4ZvoZoWBRD4RsLUHn7JvgMlKx1aDj706E6DQHMKaMvgXEXgt0vqrbc',
  );

  final _queue = PushRegistrationQueue();
  StreamSubscription<String>? _refreshSub;
  StreamSubscription<AuthState>? _authSub;
  String? _owner, _blockedOwner;
  Future<void>? _logoutFuture;
  final _tokens = <String>{};

  bool get _supported => kIsWeb ||
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  SupabaseClient get _db => Supabase.instance.client;

  void _watchAuth() {
    _authSub ??= _db.auth.onAuthStateChange.listen((state) {
      if (state.event == AuthChangeEvent.signedOut) {
        _queue.invalidate();
        _blockedOwner = null;
        _logoutFuture = null;
        _owner = null;
        _tokens.clear();
        unawaited(_refreshSub?.cancel() ?? Future<void>.value());
        _refreshSub = null;
      }
    }, onError: (Object _) {});
  }

  bool _active(String owner, int generation) =>
      _queue.isCurrent(generation) && _blockedOwner != owner &&
      _db.auth.currentUser?.id == owner;

  Future<void> registerForCurrentUser({bool requestPermission = false}) async {
    if (!_supported || Firebase.apps.isEmpty) {
      if (requestPermission) throw StateError('Push unavailable on this platform');
      return;
    }
    final owner = _db.auth.currentUser?.id;
    if (owner == null || _blockedOwner == owner) return;
    _watchAuth();
    final generation = _queue.generation;
    await _queue.run(() async {
      if (!_active(owner, generation)) return;
      final messaging = FirebaseMessaging.instance;
      final settings = requestPermission
          ? await messaging.requestPermission()
          : await messaging.getNotificationSettings();
      if (!_active(owner, generation)) return;
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        if (requestPermission) throw StateError('Check notification permissions');
        return;
      }
      final token = await messaging.getToken(vapidKey: kIsWeb ? _vapidKey : null)
          .timeout(const Duration(seconds: 25));
      if (!_active(owner, generation)) return;
      if (token == null || token.isEmpty) throw StateError('Token unavailable');
      await _syncToken(token, owner, generation);
      if (!_active(owner, generation)) return;
      await _refreshSub?.cancel();
      if (!_active(owner, generation)) return;
      _refreshSub = messaging.onTokenRefresh.listen((newToken) {
        unawaited(_queue.run(() async {
          if (_active(owner, generation)) {
            await _syncToken(newToken, owner, generation);
          }
        }).catchError((Object e) {
          debugPrint('[KRP push] token refresh failed: $e');
        }));
      });
    });
  }

  Future<void> _syncToken(String token, String owner, int generation) async {
    if (!_active(owner, generation)) return;
    if (_owner != owner) {
      _tokens.clear();
      _owner = owner;
    }
    // Record before awaiting the RPC: logout can remove an in-flight token.
    _tokens.add(token);
    await _db.rpc('admin19_device', params: {'t': token, 'enabled': true});
    if (!_active(owner, generation)) return;
    for (final old in _tokens.where((t) => t != token).toList()) {
      if (!_active(owner, generation)) return;
      await _db.rpc('admin19_device', params: {'t': old, 'enabled': false});
      _tokens.remove(old);
    }
  }

  Future<void> unregisterOnLogout() async {
    if (!_supported || Firebase.apps.isEmpty) return;
    final owner = _db.auth.currentUser?.id;
    if (owner == null) return;
    if (_blockedOwner == owner) {
      await _logoutFuture;
      return;
    }
    _watchAuth();
    _blockedOwner = owner;
    _queue.invalidate();
    final cleanup = _queue.run(() async {
      await _refreshSub?.cancel();
      _refreshSub = null;
      if (_db.auth.currentUser?.id != owner) return;
      final tokens = _owner == owner ? _tokens.toList() : <String>[];
      for (final token in tokens) {
        if (_db.auth.currentUser?.id != owner) return;
        try {
          await _db.rpc('admin19_device', params: {'t': token, 'enabled': false})
              .timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
      if (_db.auth.currentUser?.id == owner) {
        try {
          await FirebaseMessaging.instance.deleteToken()
              .timeout(const Duration(seconds: 3));
        } catch (_) {}
      }
      if (_owner == owner) {
        _owner = null;
        _tokens.clear();
      }
    });
    _logoutFuture = cleanup;
    await cleanup;
  }
}
