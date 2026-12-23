import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'firebase_options.dart';
import 'models/payment_result.dart';
import 'models/profile_edit.dart';
import 'models/student_category.dart';
import 'platform/app_url.dart';
import 'platform/foreground_push.dart' show showBrowserNotification;
import 'widgets/krp_theme.dart';
import 'screens/admin/admin_dashboard.dart';
import 'screens/facility_info_screen.dart';
import 'screens/login_screen.dart';
import 'screens/payment_result_screen.dart';
import 'screens/reset_password_screen.dart';
import 'services/auth_service.dart';
import 'services/payment_return_store.dart';

/// Booking id read from the browser address before Flutter's navigator runs.
/// The navigator rewrites an unknown path to `/`, so this has to be captured first.
String? launchPaymentBookingId;

/// SCRUM-36: message for a password reset link that came back expired or
/// invalid, read from the address before Supabase handles it.
String? launchAuthLinkError;

final GlobalKey<ScaffoldMessengerState> rootMessengerKey =
    GlobalKey<ScaffoldMessengerState>();

bool get _supportsFirebase =>
    kIsWeb ||
    defaultTargetPlatform == TargetPlatform.android ||
    defaultTargetPlatform == TargetPlatform.iOS;

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (!_supportsFirebase) return;
  if (Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  }
}

final _foregroundMessageIds = <String>{};

void setupForegroundNotificationListener() {
  FirebaseMessaging.onMessage.listen((RemoteMessage message) {
    // The authenticated inbox owns admin19 alerts (both push and realtime).
    if (message.data.containsKey('admin19')) return;
    final id = message.messageId;
    if (id != null && !_foregroundMessageIds.add(id)) return;
    final notification = message.notification;
    if (notification == null) return;

    final title = notification.title ?? 'KRP PLAY';
    final body = notification.body ?? '';

    // 1. 页面内弹出浮动提示条
    final kind = message.data['kind'];
    // Student inbox already pops saved booking/reminder notifications.
    if (kind != 'booking' && kind != 'reminder_30m') {
      rootMessengerKey.currentState?.showSnackBar(
      SnackBar(
        content: Text('$title\n$body'),
        duration: const Duration(seconds: 5),
        behavior: SnackBarBehavior.floating,
      ),
      );
    }

    // 2. 前台开着网页时，也直接弹出右下角 Chrome 系统横幅
    showBrowserNotification(title, body);
  });
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  configureAppUrl();
  launchAuthLinkError = passwordResetLinkError(currentAppUri());
  final returned = paymentReturnBookingId(currentAppUri());
  if (returned != null) {
    launchPaymentBookingId = returned;
    await PaymentReturnStore.instance.remember(returned);
  }

  if (_supportsFirebase && Firebase.apps.isEmpty) {
    await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    setupForegroundNotificationListener();
  }

  // Replace with your actual Supabase URL and Anon Key
  await Supabase.initialize(
    url: 'https://ckhpsnuiypxetkmigqua.supabase.co',
    anonKey: 'sb_publishable_jByO0pC0UVwMS5Jr1v5jhQ_VaCx8NV5',
  );

  runApp(const KrpPlayApp());
}

class KrpPlayApp extends StatelessWidget {
  const KrpPlayApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      scaffoldMessengerKey: rootMessengerKey,
      debugShowCheckedModeBanner: false,
      title: 'KRP PLAY',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF103B2B),
          primary: const Color(0xFF103B2B),
          secondary: const Color(0xFFD2F865),
        ),
        // One button style everywhere: pill shaped, 48 high (like the
        // payment result page).
        filledButtonTheme: FilledButtonThemeData(style: krpPillButton(filled: true)),
        elevatedButtonTheme: ElevatedButtonThemeData(
          style: krpPillButton(filled: true),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: krpPillButton(filled: false),
        ),
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(
            foregroundColor: const Color(0xFF103B2B),
            textStyle: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
      ),
      onGenerateRoute: _appRoute,
      onGenerateInitialRoutes: (initialRoute) {
        return [_appRoute(RouteSettings(name: initialRoute))!];
      },
    );
  }
}

Route<dynamic>? _appRoute(RouteSettings settings) {
  final name = settings.name ?? Navigator.defaultRouteName;
  return MaterialPageRoute<void>(
    settings: RouteSettings(name: name),
    builder: (_) => const AuthWrapper(),
  );
}

class AuthWrapper extends StatefulWidget {
  const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  String? _profileUserId;
  Future<dynamic>? _profileFuture;
  bool _paymentReturnHandled = false;

  // Kept for the life of this screen. Asking for it again in build() starts from
  // "waiting", which replaces the signed-in screen and closes its menu.
  final _authChanges = Supabase.instance.client.auth.onAuthStateChange;

  // SCRUM-36: a reset link signed the user in; ask for a new password first.
  bool _recoveringPassword = false;
  StreamSubscription<AuthState>? _recoverySub;

  @override
  void initState() {
    super.initState();
    _recoverySub = Supabase.instance.client.auth.onAuthStateChange.listen(
      (state) {
        if (state.event == AuthChangeEvent.passwordRecovery && mounted) {
          setState(() => _recoveringPassword = true);
        } else if (state.event == AuthChangeEvent.signedOut && mounted) {
          setState(() => _recoveringPassword = false);
        }
      },
      onError: (_) {}, // a bad link is shown on the sign-in screen instead
    );
  }

  @override
  void dispose() {
    _recoverySub?.cancel();
    super.dispose();
  }

  String? get _paymentReturnBookingId {
    if (_paymentReturnHandled) return null;
    final routeName = ModalRoute.settingsOf(context)?.name;
    final fromRoute = routeName == null
        ? null
        : paymentReturnBookingId(Uri.parse(routeName));
    return launchPaymentBookingId ??
        fromRoute ??
        paymentReturnBookingId(currentAppUri());
  }

  Future<dynamic> _profileFor(String userId) {
    if (_profileUserId != userId || _profileFuture == null) {
      _profileUserId = userId;
      _profileFuture = AuthService().getCurrentProfile();
    }
    return _profileFuture!;
  }

  @override
  Widget build(BuildContext context) {
    // Listen to Supabase authentication state changes
    return StreamBuilder(
      stream: _authChanges,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }

        // Dynamically get the session to avoid copy-paste bracket issues
        dynamic data = snapshot.data;
        final session = data?.session;

        // If no session exists, show Login Screen
        if (session == null) {
          _profileUserId = null;
          _profileFuture = null;
          final linkError = launchAuthLinkError;
          launchAuthLinkError = null; // show it once
          return AuthScreen(linkError: linkError);
        }

        if (_recoveringPassword) {
          return ResetPasswordScreen(
            onDone: () => setState(() => _recoveringPassword = false),
          );
        }

        // If session exists, fetch profile to determine role
        return FutureBuilder(
          future: _profileFor(session.user.id),
          builder: (context, profileSnapshot) {
            if (profileSnapshot.connectionState == ConnectionState.waiting) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }

            dynamic profile = profileSnapshot.data;
            if (profileSnapshot.hasError) {
              return Scaffold(
                body: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text(
                        'We couldn’t load your profile. Please sign in again to retry.',
                      ),
                      TextButton(
                        onPressed: () => AuthService().signOut(),
                        child: const Text('Sign out'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (profile == null) return const AuthScreen(completeProfile: true);

            // Route based on role from public.profiles
            if (profile['role'] == 'admin') {
              return AdminHomeScreen(onLogout: () => AuthService().signOut());
            }
            final returnedBooking = _paymentReturnBookingId;
            if (returnedBooking != null) {
              return PaymentResultScreen(
                bookingId: returnedBooking,
                email: profile['email']?.toString() ?? '',
                onHome: () {
                  launchPaymentBookingId = null;
                  PaymentReturnStore.instance.clear();
                  clearPaymentReturnUrl();
                  setState(() => _paymentReturnHandled = true);
                },
              );
            } else {
              return FacilityInfoScreen(
                key: ValueKey(session.user.id),
                // SCRUM-38: pass the stored value (krp / non_krp), or '' if not set.
                category:
                    StudentCategory.parse(profile['student_category'])?.value ??
                    '',
                email: profile['email'] ?? '',
                studentName: profile['full_name'] ?? '',
                contact: profile['phone_number'] ?? '',
                matric: profile['matric_number'] ?? '',
                onLogout: () => AuthService().signOut(),
              );
            }
          },
        );
      },
    );
  }
}