// SCRUM-36: profile checks, password checks and reset link errors.
import 'package:flutter_test/flutter_test.dart';
import 'package:krp_play/models/profile_edit.dart';
import 'package:krp_play/services/auth_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  group('validateContact', () {
    test('accepts Malaysian formats', () {
      for (final ok in ['0123456789', '+60 12-345 6789', '012-3456789']) {
        expect(validateContact(ok), isNull, reason: ok);
      }
    });
    test('refuses letters and wrong lengths (QA defect D08)', () {
      expect(validateContact('01234abcde'), contains('only have digits'));
      expect(validateContact('12345'), contains('9 to 15'));
      expect(validateContact('1' * 16), contains('9 to 15'));
      expect(validateContact('  '), contains('Please enter'));
    });
  });

  test('validateProfile checks name, contact and matric', () {
    String? check({String n = 'Ali', String c = '0123456789', String m = ''}) =>
        validateProfile(fullName: n, contact: c, matric: m);
    expect(check(), isNull);
    expect(check(n: ' a '), contains('full name'));
    expect(check(n: 'x' * 81), contains('at most 80'));
    expect(check(c: 'abc'), isNotNull);
    expect(check(m: 'A24CS0302'), isNull);
    expect(check(m: 'A24/CS'), contains('Matric'));
  });

  test('only name, contact and matric are ever sent', () {
    final values = profileUpdateValues(
      fullName: ' Ali ',
      contact: ' 0123456789 ',
      matric: ' a24cs0302 ',
    );
    expect(values.keys, unorderedEquals(['full_name', 'phone_number', 'matric_number']));
    expect(values['full_name'], 'Ali');
    expect(values['matric_number'], 'A24CS0302');
    expect(
      profileUpdateValues(fullName: 'Ali', contact: '0123456789', matric: ' ')['matric_number'],
      isNull,
    );
  });

  test('validateNewPassword', () {
    expect(validateNewPassword('12345', '12345'), contains('at least 6'));
    expect(validateNewPassword('secret12', 'secret13'), 'Passwords do not match.');
    expect(validateNewPassword('secret12', 'secret12'), isNull);
  });

  group('passwordResetLinkError', () {
    test('expired link in the #fragment', () {
      final uri = Uri.parse(
        'http://localhost:51187/#error=access_denied&error_code=otp_expired'
        '&error_description=Email+link+is+invalid+or+has+expired',
      );
      expect(passwordResetLinkError(uri), contains('expired'));
    });
    test('other errors in the query', () {
      final uri = Uri.parse('http://localhost/?error=server_error');
      expect(passwordResetLinkError(uri), contains('invalid'));
    });
    test('normal addresses have no error', () {
      expect(passwordResetLinkError(Uri.parse('http://localhost/')), isNull);
      expect(passwordResetLinkError(Uri.parse('http://localhost/#/home')), isNull);
      expect(passwordResetLinkError(Uri()), isNull);
    });
  });

  group('messages', () {
    test('server profile checks become clear messages', () {
      expect(
        AuthService.messageForError(
          const PostgrestException(message: 'PROFILE_CONTACT_INVALID', code: '22023'),
        ),
        contains('no letters'),
      );
      expect(
        AuthService.messageForError(
          const PostgrestException(message: 'permission denied', code: '42501'),
        ),
        contains('only change your name'),
      );
    });
    test('password change errors', () {
      expect(
        AuthService.messageForError(
          const AuthException('x', code: 'same_password'),
        ),
        contains('different'),
      );
      expect(
        AuthService.messageForError(
          const AuthException('x', code: 'reauthentication_needed'),
        ),
        contains('sign in again'),
      );
    });
    test('refused saves show their own message', () {
      expect(
        AuthService.messageForError(const ProfileSaveException('Not saved.')),
        'Not saved.',
      );
    });
  });
}
