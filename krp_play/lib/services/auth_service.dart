import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/profile_edit.dart';

/// SCRUM-36: a profile save that the app refused or that changed nothing.
class ProfileSaveException implements Exception {
  final String message;
  const ProfileSaveException(this.message);
  @override
  String toString() => message;
}

class AuthService {
  /// Tests pass their own [client]; the app uses the shared one.
  AuthService({SupabaseClient? client}) : _client = client;

  final SupabaseClient? _client;
  SupabaseClient get _supabase => _client ?? Supabase.instance.client;

  /// SCRUM-37: the original error for developers, without personal details.
  /// Server messages can repeat an email or matric number, so only the type
  /// and code are kept. Never log the request, which contains the password.
  static String logSummary(Object error) {
    if (error is AuthException) {
      return 'AuthException(code: ${error.code}, status: ${error.statusCode})';
    }
    if (error is PostgrestException) {
      return 'PostgrestException(code: ${error.code})';
    }
    return error.runtimeType.toString();
  }

  /// Keep provider errors and database details out of user-facing messages.
  static String messageForError(Object error) {
    if (error is AuthException) {
      switch (error.code) {
        case 'invalid_credentials':
          return 'Email or password is incorrect. New here? Please register first.';
        case 'email_not_confirmed':
          return 'Please verify your email before signing in. Check your inbox and spam folder.';
        case 'user_already_exists':
          return 'An account with this email already exists. Please sign in.';
        case 'weak_password':
          return 'Please choose a stronger password with at least 6 characters.';
        case 'over_request_rate_limit':
        case 'over_email_send_rate_limit':
          return 'Too many attempts. Please wait a moment and try again.';
        case 'signup_disabled':
          return 'Registration is temporarily unavailable. Please try again later.';
        case 'email_address_invalid':
          return 'Please enter a valid email address.';
        case 'same_password':
          return 'Your new password must be different from the old one.';
        case 'reauthentication_needed':
        case 'session_not_found':
        case 'session_expired':
          return 'For your safety, please sign out and sign in again, '
              'then change your password.';
        case 'otp_expired':
          return 'This password reset link has expired. Please request a new one.';
      }
    }
    if (error is ProfileSaveException) return error.message;
    if (error is PostgrestException) {
      if (error.message.contains('PROFILE_CONTACT_INVALID')) {
        return 'Contact number must have 9 to 15 digits, with no letters.';
      }
      if (error.message.contains('PROFILE_NAME_INVALID')) {
        return 'Please enter your full name (2 to $profileNameMax characters).';
      }
      if (error.message.contains('PROFILE_MATRIC_INVALID')) {
        return 'Matric number can only have 4 to 20 letters and digits.';
      }
      if (error.code == '42501') {
        return 'You can only change your name, contact and matric number.';
      }
      if (error.code == '23505') {
        return 'These profile details are already in use. Check your matric number and email, or sign in to your existing account.';
      }
      return 'We couldn’t save or load your profile. Please try again.';
    }
    final text = error.toString();
    final lower = text.toLowerCase();
    if (lower.contains('socketexception') ||
        lower.contains('clientexception') ||
        lower.contains('failed to fetch') ||
        lower.contains('network') ||
        lower.contains('connection') ||
        lower.contains('timed out') ||
        lower.contains('timeoutexception')) {
      return 'Unable to connect. Check your internet connection and try again.';
    }
    const formMessages = [
      'Please accept the student declaration.',
      'Passwords do not match.',
      'Please enter your name and student category.',
      'Sign in to complete registration.',
    ];
    final clean = text.replaceFirst('Exception: ', '');
    if (formMessages.contains(clean) ||
        clean.startsWith('Check your email to confirm registration')) {
      return clean;
    }
    return 'We couldn’t complete your request. Please try again.';
  }

  // Sign Up & Create Profile
  signUp({
    required String email,
    required String password,
    required String fullName,
    required String matricNumber,
    required String contactNumber,
    required String studentCategory,
  }) async {
    final details = <String, dynamic>{
      'full_name': fullName.trim(),
      'matric_number': matricNumber.trim().isEmpty ? null : matricNumber.trim(),
      'phone_number': contactNumber.trim(),
      'student_category': studentCategory,
    };
    if (fullName.trim().isEmpty ||
        !['krp', 'non_krp'].contains(studentCategory)) {
      throw Exception('Please enter your name and student category.');
    }

    // A signed-in account without a profile must complete registration.
    // Verify the password before writing any profile for an existing account.
    if (_supabase.auth.currentUser?.email?.toLowerCase() ==
        email.toLowerCase()) {
      await signIn(email: email, password: password);
    } else {
      try {
        final response = await _supabase.auth.signUp(
          email: email,
          password: password,
          data: details,
        );
        if (response.session == null) {
          throw Exception(
            'Check your email to confirm registration, then sign in. '
            'If this account already exists, sign in to complete its profile.',
          );
        }
      } on AuthException catch (error) {
        if (error.code != 'user_already_exists') rethrow;
        await signIn(email: email, password: password);
      }
    }

    final user = _supabase.auth.currentUser;
    if (user == null) throw Exception('Sign in to complete registration.');
    final existing = await getCurrentProfile();
    if (existing == null) {
      // Recovery for accounts created before the atomic signup trigger.
      await _supabase.from('profiles').insert({
        'id': user.id,
        'email': user.email,
        ...details,
        'role': 'student',
      });
    }
    // Emit a fresh auth event after the profile exists so AuthWrapper reloads.
    await _supabase.auth.refreshSession();
  }

  // Sign In
  signIn({required String email, required String password}) async {
    await _supabase.auth.signInWithPassword(email: email, password: password);
  }

  /// SCRUM-36: email a password reset link. [redirectTo] is where the link
  /// opens the app (the web address of this app), or null for the default.
  Future<void> sendPasswordReset(String email, {String? redirectTo}) async {
    await _supabase.auth.resetPasswordForEmail(
      email.trim(),
      redirectTo: redirectTo,
    );
  }

  /// SCRUM-36: set a new password for the signed-in user (also used after a
  /// reset link signs the user in).
  Future<void> updatePassword(String password, String confirm) async {
    final problem = validateNewPassword(password, confirm);
    if (problem != null) throw ProfileSaveException(problem);
    await _supabase.auth.updateUser(UserAttributes(password: password));
  }

  /// SCRUM-36: save the fields a student may change, and return the row as
  /// saved by the database. Throws if nothing was saved, so the app never
  /// says "saved" when it was not.
  Future<Map<String, dynamic>> updateProfile({
    required String fullName,
    required String contact,
    required String matric,
  }) async {
    final problem = validateProfile(
      fullName: fullName,
      contact: contact,
      matric: matric,
    );
    if (problem != null) throw ProfileSaveException(problem);
    final user = _supabase.auth.currentUser;
    if (user == null) {
      throw const ProfileSaveException('Please sign in again to save your profile.');
    }
    final saved = await _supabase
        .from('profiles')
        .update(
          profileUpdateValues(
            fullName: fullName,
            contact: contact,
            matric: matric,
          ),
        )
        .eq('id', user.id)
        .select('full_name, phone_number, matric_number')
        .maybeSingle();
    if (saved == null) {
      throw const ProfileSaveException(
        'Your profile was not saved. Please sign in again and retry.',
      );
    }
    return Map<String, dynamic>.from(saved);
  }

  // Sign Out
  signOut() async {
    await _supabase.auth.signOut();
  }

  // Fetch Current User Profile
  getCurrentProfile() async {
    final user = _supabase.auth.currentUser;
    if (user == null) return null;

    final data = await _supabase
        .from('profiles')
        .select()
        .eq('id', user.id)
        .maybeSingle();

    return data;
  }
}
