import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/diagnostics/data_scrubber.dart';

void main() {
  group('scrubSensitiveText', () {
    test('masque les adresses e-mail', () {
      expect(
        scrubSensitiveText('Échec pour awa.ouedraogo@exemple.bf'),
        'Échec pour [email]',
      );
    });

    test('masque les numéros de téléphone burkinabè', () {
      expect(
        scrubSensitiveText('Appel au +226 70 12 34 56'),
        'Appel au [telephone]',
      );
      expect(scrubSensitiveText('Tel 70123456'), 'Tel [telephone]');
    });

    test('masque les jetons JWT et les en-têtes Bearer', () {
      expect(
        scrubSensitiveText(
          'Jeton eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxIn0.c2lnbmF0dXJl',
        ),
        'Jeton [jeton]',
      );
      expect(
        scrubSensitiveText('Authorization: Bearer abc.def-ghi'),
        'Authorization: Bearer [jeton]',
      );
    });

    test('masque les paramètres sensibles des adresses', () {
      expect(
        scrubSensitiveText('/verify?token=abc123&type=recovery'),
        '/verify?[parametre-masque]&type=recovery',
      );
    });

    test('masque les codes de livraison et de retrait', () {
      expect(scrubSensitiveText('LIVRAISON:482913'), 'LIVRAISON:[code]');
      expect(scrubSensitiveText('Code : 4821'), '[code-masque]');
    });

    test('masque les identifiants UUID', () {
      expect(
        scrubSensitiveText(
          'Commande 3f2504e0-4f89-11d3-9a0c-0305e82c3301 introuvable',
        ),
        'Commande [id] introuvable',
      );
    });

    test('laisse intact un message sans donnée personnelle', () {
      const message = 'RangeError: index 3 hors limites (framework.dart:961)';
      expect(scrubSensitiveText(message), message);
    });
  });
}
