import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/legal/legal_texts.dart';

void main() {
  group('règlement de la marketplace', () {
    test('couvre chaque rôle, les interdits, les retours et les litiges', () {
      for (final title in [
        '1. Règles pour tous',
        '2. Clients',
        '3. Fournisseurs et vendeurs',
        '4. Prestataires de services',
        '5. Livreurs',
        '6. Produits et services interdits',
        '7. Retours et remboursements',
        '8. Litiges',
        '9. Sanctions',
      ]) {
        expect(kRulesText.contains(title), isTrue, reason: title);
      }
    });

    test('reprend les informations de la société et le délai de réponse aux litiges', () {
      expect(kRulesText.contains('RCCM'), isTrue);
      expect(kRulesText.contains('72 heures'), isTrue);
      expect(kRulesVersion, kTermsVersion);
    });

    test('ne promet pas de remboursement garanti', () {
      expect(kRulesText.contains('remboursé intégralement'), isFalse);
      expect(kRulesText.contains('remboursé en entier'), isFalse);
    });

    test('les conditions générales renvoient au règlement', () {
      expect(kTermsText.contains('Règlement de la marketplace'), isTrue);
    });
  });

  test('informations légales : repères tant que rien n’est renseigné', () {
    expect(legalField('', 'numéro'), '[numéro]');
    expect(legalField('  00012345A ', 'numéro'), '00012345A');
    expect(kTermsText.contains('RCCM : '), isTrue);
    expect(legalInfoIncomplete, isTrue);
  });
}
