// SCRUM-36: "Forgot password?" on the sign-in screen.
// The reply is the same whether or not the email has an account, so nobody
// can use this to find out who is registered.
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../services/auth_service.dart';

final _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

Future<void> showForgotPasswordDialog(
  BuildContext context,
  AuthService auth,
  String initialEmail,
) async {
  final email = TextEditingController(text: initialEmail.trim());
  final address = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Reset your password'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            'Enter your account email. We will send you a link to set a new password.',
            style: TextStyle(fontSize: 13),
          ),
          const SizedBox(height: 12),
          TextField(
            key: const Key('reset-email'),
            controller: email,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(
              labelText: 'Email address',
              border: OutlineInputBorder(),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(dialogContext, email.text.trim()),
          child: const Text('Send link'),
        ),
      ],
    ),
  );
  email.dispose();
  if (address == null || !context.mounted) return;

  final messenger = ScaffoldMessenger.of(context);
  void say(String text) =>
      messenger.showSnackBar(SnackBar(content: Text(text)));
  if (!_emailPattern.hasMatch(address)) {
    say('Please enter a valid email address.');
    return;
  }
  try {
    await auth.sendPasswordReset(
      address,
      // The link opens this web app, where a new password is set.
      redirectTo: kIsWeb ? Uri.base.origin : null,
    );
    say(
      'If an account uses that email, a reset link is on its way. '
      'Check your inbox and spam folder.',
    );
  } catch (e) {
    debugPrint('Password reset email failed: ${AuthService.logSummary(e)}');
    say(AuthService.messageForError(e));
  }
}
