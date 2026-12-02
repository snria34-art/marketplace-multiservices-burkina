import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/core/auth/burkina_phone_number.dart';

void main() {
  group('BurkinaPhoneNumber.tryParse', () {
    test('accepts common mobile formats and normalizes to E.164', () {
      for (final input in [
        '70123456',
        '70 12 34 56',
        '+226 70 12 34 56',
        '0022670123456',
        '226-70-12-34-56',
        ' (+226) 70.12.34.56 ',
      ]) {
        final number = BurkinaPhoneNumber.tryParse(input);
        expect(number, isNotNull, reason: input);
        expect(number!.e164, '+22670123456', reason: input);
      }
    });

    test('accepts Orange, Moov and Telecel prefixes', () {
      expect(BurkinaPhoneNumber.tryParse('56123456')?.e164, '+22656123456');
      expect(BurkinaPhoneNumber.tryParse('65123456')?.e164, '+22665123456');
      expect(BurkinaPhoneNumber.tryParse('78123456')?.e164, '+22678123456');
    });

    test('rejects landlines, wrong lengths, foreign codes and letters', () {
      for (final input in [
        null,
        '',
        '25301234', // fixe
        '7012345',
        '701234567',
        '+225 70 12 34 56', // Côte d'Ivoire
        '7012345a',
        '+33612345678',
      ]) {
        expect(BurkinaPhoneNumber.tryParse(input), isNull, reason: '$input');
      }
    });

    test('formats for display', () {
      expect(BurkinaPhoneNumber.tryParse('70123456')!.display, '+226 70 12 34 56');
    });
  });

  test('isValidSmsCode requires exactly six digits', () {
    expect(isValidSmsCode('123456'), isTrue);
    expect(isValidSmsCode(' 123456 '), isTrue);
    expect(isValidSmsCode('12345'), isFalse);
    expect(isValidSmsCode('12345a'), isFalse);
    expect(isValidSmsCode(null), isFalse);
  });

  group('describePhoneAuthError', () {
    test('explains a disabled SMS provider without technical details', () {
      final message = describePhoneAuthError(Exception('Unsupported phone provider'));
      expect(message, contains('pas encore activée'));
    });

    test('maps expired codes and rate limits', () {
      expect(describePhoneAuthError(Exception('Token has expired or is invalid')), contains('expiré'));
      expect(describePhoneAuthError(Exception('429 Too many requests')), contains('Trop de tentatives'));
    });

    test('falls back to a generic message', () {
      expect(describePhoneAuthError(Exception('boom')), 'Échec de la connexion par SMS. Réessayez.');
    });
  });
}
