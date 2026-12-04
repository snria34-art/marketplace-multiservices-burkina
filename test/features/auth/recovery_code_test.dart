import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/auth/presentation/forgot_password_page.dart';

void main() {
  test('code reçu par e-mail', () {
    expect(normalizeEmailCode('123 456'), '123456');
    expect(normalizeEmailCode(' 12345678 '), '12345678');
    expect(normalizeEmailCode('12345'), isNull);
    expect(normalizeEmailCode(''), isNull);
  });

  test('erreurs en français', () {
    expect(recoveryCodeError('AuthApiException: Token has expired or is invalid'), startsWith('Code incorrect'));
    expect(recoveryCodeError('New password should be different from the old password (same_password)'), startsWith('Choisissez'));
  });
}
