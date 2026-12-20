// SCRUM-36: what a student may change on their own profile, and the checks.
// Role and student category are NOT here: only an admin may change them, and
// the database refuses it too (column grant in database/atomic_checkout.sql,
// own-row rule in database/profile_self_update.sql).

const profileNameMax = 80;
const passwordMinLength = 6; // same as sign-up and the Supabase setting

/// Contact number: digits with optional +, spaces or dashes, 9 to 15 digits.
/// Letters are refused (QA defect D08).
String? validateContact(String value) {
  final v = value.trim();
  if (v.isEmpty) return 'Please enter your contact number.';
  if (!RegExp(r'^\+?[0-9][0-9 \-]*$').hasMatch(v)) {
    return 'Contact number can only have digits, spaces, dashes and a leading +.';
  }
  final digits = v.replaceAll(RegExp(r'[^0-9]'), '').length;
  if (digits < 9 || digits > 15) {
    return 'Contact number must have 9 to 15 digits.';
  }
  return null;
}

/// Why the profile cannot be saved, or null when it is fine.
String? validateProfile({
  required String fullName,
  required String contact,
  required String matric,
}) {
  final name = fullName.trim();
  if (name.length < 2) return 'Please enter your full name.';
  if (name.length > profileNameMax) {
    return 'Full name must be at most $profileNameMax characters.';
  }
  final contactProblem = validateContact(contact);
  if (contactProblem != null) return contactProblem;
  final m = matric.trim();
  if (m.isNotEmpty && !RegExp(r'^[A-Za-z0-9]{4,20}$').hasMatch(m)) {
    return 'Matric number can only have 4 to 20 letters and digits.';
  }
  return null;
}

/// Why a new password cannot be used, or null when it is fine.
String? validateNewPassword(String password, String confirm) {
  if (password.length < passwordMinLength) {
    return 'Use at least $passwordMinLength characters for your password.';
  }
  if (password != confirm) return 'Passwords do not match.';
  return null;
}

/// The only columns a student's profile save sends.
Map<String, dynamic> profileUpdateValues({
  required String fullName,
  required String contact,
  required String matric,
}) => {
  'full_name': fullName.trim(),
  'phone_number': contact.trim(),
  'matric_number': matric.trim().isEmpty ? null : matric.trim().toUpperCase(),
};

/// Message for a password reset link that came back with an error, read from
/// the address the email link opened (query or #fragment). Null when fine.
String? passwordResetLinkError(Uri uri) {
  final values = <String, String>{...uri.queryParameters};
  if (uri.fragment.contains('=')) {
    try {
      values.addAll(Uri.splitQueryString(uri.fragment));
    } catch (_) {}
  }
  final code = values['error_code'] ?? values['error'];
  if (code == null || code.isEmpty) return null;
  if (code == 'otp_expired') {
    return 'This password reset link has expired or was already used. '
        'Please request a new one.';
  }
  return 'This password reset link is invalid. Please request a new one.';
}
