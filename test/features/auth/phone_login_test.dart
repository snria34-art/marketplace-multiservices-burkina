import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/auth/presentation/sign_in_page.dart';

void main() {
  test('numéro burkinabè normalisé', () {
    expect(normalizeBurkinaPhone('70 12 34 56'), '+22670123456');
    expect(normalizeBurkinaPhone('+226 70-12-34-56'), '+22670123456');
    expect(normalizeBurkinaPhone('0022676543210'), '+22676543210');
    expect(normalizeBurkinaPhone('1234'), isNull);
    expect(normalizeBurkinaPhone('+33612345678'), isNull);
  });

  test('messages d’erreur en français', () {
    expect(phoneAuthError('AuthApiException: Token has expired or is invalid'), startsWith('Code incorrect'));
    expect(phoneAuthError('For security purposes, you can only request this after 45 seconds'), startsWith('Trop de demandes'));
    expect(phoneAuthError('Error sending sms via hook'), startsWith('Le SMS'));
  });

  test('inscription avec un e-mail déjà utilisé', () {
    expect(isRepeatedSignUp(0), isTrue);
    expect(isRepeatedSignUp(1), isFalse);
    expect(isRepeatedSignUp(null), isFalse);
    expect(emailAuthError('AuthApiException(message: Invalid login credentials)'), 'E-mail ou mot de passe incorrect.');
    expect(emailAuthError('Email not confirmed'), startsWith('Confirmez'));
  });
}
