import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/address_text.dart';
import 'package:marketplace_multiservices_burkina/core/format/status_text.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/product_grid.dart';

void main() {
  group('Codes de la base traduits (captures du 27 déc.)', () {
    test('vérification et état du compte', () {
      expect(verificationLabel('VERIFIED'), 'Vérifié');
      expect(verificationLabel('UNVERIFIED'), 'Non vérifié');
      expect(verificationLabel(null), 'Non vérifié');
      expect(accountStatusLabel('ACTIVE'), 'Actif');
      expect(accountStatusLabel('BLOCKED'), 'Bloqué');
    });
    test('moyen de paiement', () {
      expect(paymentMethodLabel('CASH_ON_DELIVERY'), 'Paiement à la livraison');
      expect(paymentMethodLabel('ORANGE_MONEY'), 'Orange Money');
    });
    test('rôles des agents et du chef des livreurs', () {
      expect(proRoleLabel('AGENT_MANAGER'), 'Agent gérant');
      expect(proRoleLabel('DELIVERY_CHIEF'), 'Chef des livreurs');
      expect(proRoleLabel('AGENT_NOUVEAU'), 'Agent');
    });
    test('journal des réparations et dates', () {
      expect(repairLabel('RELEASE_STALE_AI_SCAN_LOCK'), isNot(contains('_')));
      expect(repairStatusLabel('SKIPPED'), 'Rien à faire');
      expect(frDate('2026-12-27'), '27/12/2026');
    });
  });

  test('adresse vue par l\'agent : ni identifiant, ni coordonnées, ni « true »', () {
    final text = deliveryAddressText({
      'id': 'a2a0a3f6-aa81-40aa-82e0-54602f79a440',
      'city': 'Ouagadougou',
      'label': 'Maison',
      'latitude': 12.3714,
      'longitude': -1.5197,
      'is_default': true,
      'address_line': 'Secteur 15, près du marché',
      'recipient_name': 'Awa',
    });
    expect(text, isNot(contains('a2a0a3f6')));
    expect(text, isNot(contains('12.3714')));
    expect(text, isNot(contains('true')));
    expect(text, contains('Secteur 15'));
  });

  test('« 1 vendu » au singulier', () {
    expect(soldLabel(1), '1 vendu');
    expect(soldLabel(12), '12 vendus');
  });

  test('countText accorde le nombre avec les mots marqués (s)', () {
    expect(countText(0, 'commande(s) livrée(s)'), '0 commande livrée');
    expect(countText(1, 'commande(s) livrée(s)'), '1 commande livrée');
    expect(countText(3, 'commande(s) livrée(s)'), '3 commandes livrées');
    expect(countText('12', 'vendu(s)'), '12 vendus');
    expect(countText(null, 'vente(s)'), '0 vente');
    expect(countText(2, 'devis reçu(s)'), '2 devis reçus');
  });
}
