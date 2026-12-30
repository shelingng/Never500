import 'package:flutter/material.dart';

class PasswordRules {
  static bool hasMinLength(String p) => p.length >= 8;
  static bool hasUpper(String p) => RegExp(r'[A-Z]').hasMatch(p);
  static bool hasLower(String p) => RegExp(r'[a-z]').hasMatch(p);
  static bool hasDigit(String p) => RegExp(r'[0-9]').hasMatch(p);
  static bool hasSpecial(String p) =>
      RegExp(r'[!@#$%^&*(),.?":{}|<>_\-+=\[\]\\\/~`]').hasMatch(p);

  static bool isValid(String p) =>
      hasMinLength(p) &&
      hasUpper(p) &&
      hasLower(p) &&
      hasDigit(p) &&
      hasSpecial(p);

  static String? validate(String p) {
    if (!hasMinLength(p)) return 'Password must be at least 8 characters.';
    if (!hasUpper(p)) return 'Include at least 1 uppercase letter (A-Z).';
    if (!hasLower(p)) return 'Include at least 1 lowercase letter (a-z).';
    if (!hasDigit(p)) return 'Include at least 1 number (0-9).';
    if (!hasSpecial(p)) {
      return 'Include at least 1 special character (!@#\$%^&*).';
    }
    return null;
  }
}

class PasswordChecklist extends StatelessWidget {
  final String password;
  const PasswordChecklist({super.key, required this.password});

  Widget _item(String label, bool ok) => Padding(
    padding: const EdgeInsets.only(top: 3),
    child: Row(
      children: [
        Icon(
          ok ? Icons.check_circle : Icons.radio_button_unchecked,
          size: 15,
          color: ok ? const Color(0xFF103B2B) : Colors.grey,
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: ok ? const Color(0xFF103B2B) : Colors.grey.shade600,
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _item('At least 8 characters', PasswordRules.hasMinLength(password)),
        _item('At least 1 uppercase letter (A-Z)', PasswordRules.hasUpper(password)),
        _item('At least 1 lowercase letter (a-z)', PasswordRules.hasLower(password)),
        _item('At least 1 number (0-9)', PasswordRules.hasDigit(password)),
        _item('At least 1 special character (!@#\$%^&*)', PasswordRules.hasSpecial(password)),
      ],
    ),
  );
}