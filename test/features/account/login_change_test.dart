import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/error_text.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/login_change_page.dart';

void main() {
  group('newLoginEmailError', () {
    test('adresse valable', () {
      expect(newLoginEmailError(' Awa@Exemple.bf ', current: 'old@exemple.bf'), isNull);
      expect(newLoginEmailError('awa@exemple.bf'), isNull);
    });

    test('vide, invalide ou identique', () {
      expect(newLoginEmailError(''), 'Saisissez la nouvelle adresse e-mail.');
      expect(newLoginEmailError('awa@exemple'), 'Adresse e-mail invalide.');
      expect(newLoginEmailError('awa exemple.bf'), 'Adresse e-mail invalide.');
      expect(newLoginEmailError('AWA@exemple.bf', current: 'awa@exemple.bf'),
          'C’est déjà votre adresse de connexion.');
    });
  });

  group('newLoginPhoneError', () {
    test('numéro du Burkina accepté', () {
      expect(newLoginPhoneError('70 12 34 56'), isNull);
      expect(newLoginPhoneError('+226 76 00 00 00', current: '22670123456'), isNull);
    });

    test('numéro invalide ou déjà utilisé', () {
      expect(newLoginPhoneError('12345'), isNotNull);
      expect(newLoginPhoneError('70 12 34 56', current: '22670123456'),
          'C’est déjà votre numéro de connexion.');
    });
  });

  test('loginPhoneLabel', () {
    expect(loginPhoneLabel('22670123456'), '+226 70 12 34 56');
    expect(loginPhoneLabel(null), 'Aucun');
    expect(loginPhoneLabel(''), 'Aucun');
  });

  test('erreurs de connexion en français', () {
    expect(
      friendlyError('AuthApiException(message: A user with this email address has already been registered, statusCode: 422, code: email_exists)'),
      'Cette adresse e-mail est déjà utilisée par un autre compte.',
    );
    expect(
      friendlyError('AuthApiException(message: Phone number already registered, statusCode: 422, code: phone_exists)'),
      'Ce numéro est déjà utilisé par un autre compte.',
    );
    expect(
      friendlyError('AuthApiException(message: Email rate limit exceeded, statusCode: 429, code: over_email_send_rate_limit)'),
      'Trop d’e-mails envoyés. Patientez quelques minutes puis réessayez.',
    );
    expect(
      friendlyError('AuthApiException(message: Token has expired or is invalid, statusCode: 403, code: otp_expired)'),
      'Code incorrect ou expiré. Demandez un nouveau code.',
    );
  });
}
