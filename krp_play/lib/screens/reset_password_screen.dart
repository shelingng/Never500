// SCRUM-36: shown after a password reset link signs the user in.
import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../widgets/password_rules.dart';

class ResetPasswordScreen extends StatefulWidget {
  const ResetPasswordScreen({
    super.key,
    required this.onDone,
    this.authService,
  });

  /// Called after the new password is saved, or when the user cancels.
  final VoidCallback onDone;
  final AuthService? authService;

  @override
  State<ResetPasswordScreen> createState() => _ResetPasswordScreenState();
}

class _ResetPasswordScreenState extends State<ResetPasswordScreen> {
  static const _green = Color(0xFF103B2B);
  late final AuthService _auth = widget.authService ?? AuthService();
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _saving = false;
  bool _show = false;
  String _error = '';

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final pwError = PasswordRules.validate(_password.text);
    if (pwError != null) {
      setState(() => _error = pwError);
      return;
    }
    setState(() {
      _saving = true;
      _error = '';
    });
    try {
      await _auth.updatePassword(_password.text, _confirm.text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Password changed. You are signed in.')),
      );
      widget.onDone();
    } catch (e) {
      debugPrint('Password reset failed: ${AuthService.logSummary(e)}');
      if (mounted) setState(() => _error = AuthService.messageForError(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _cancel() async {
    await _auth.signOut();
    widget.onDone();
  }

  InputDecoration _box(String label) => InputDecoration(
    labelText: label,
    prefixIcon: const Icon(Icons.lock_outline, color: _green),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF7F9F7),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Card(
            color: Colors.white,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
            ),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Set a new password',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Choose a new password for your KRP PLAY account.',
                    style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    key: const Key('new-password'),
                    controller: _password,
                    obscureText: !_show,
                    onChanged: (_) => setState(() {}),
                    decoration: _box('New password'),
                  ),
                  const SizedBox(height: 8),
                  PasswordChecklist(password: _password.text),
                  const SizedBox(height: 6),
                  TextField(
                    key: const Key('confirm-password'),
                    controller: _confirm,
                    obscureText: !_show,
                    decoration: _box('Confirm new password'),
                    onSubmitted: (_) => _saving ? null : _save(),
                  ),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => setState(() => _show = !_show),
                      child: Text(_show ? 'Hide password' : 'Show password'),
                    ),
                  ),
                  if (_error.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error,
                        style: const TextStyle(color: Colors.red, fontSize: 13),
                      ),
                    ),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _green,
                      minimumSize: const Size.fromHeight(52),
                    ),
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          )
                        : const Text('Save new password'),
                  ),
                  TextButton(
                    onPressed: _saving ? null : _cancel,
                    child: const Text('Cancel and sign out'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}