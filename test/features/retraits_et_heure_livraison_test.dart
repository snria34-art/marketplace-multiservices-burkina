import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/courier/presentation/courier_labels.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_finance_page.dart'
    show payoutDetailsText, payoutStatusText;

void main() {
  group('heure de livraison souhaitée (livreur)', () {
    test('affichée en français quand le client l’a choisie', () {
      final at = DateTime(2026, 12, 27, 12, 5);
      expect(wishedDeliveryLabel({'requested_delivery_at': at.toIso8601String()}),
          'Livraison souhaitée : 27/12/2026 à 12 h 05');
    });

    test('rien quand le client n’a pas choisi d’heure', () {
      expect(wishedDeliveryLabel({'requested_delivery_at': null}), isNull);
      expect(wishedDeliveryLabel(const {}), isNull);
    });
  });

  group('versements du vendeur', () {
    test('statuts en français', () {
      expect(payoutStatusText('PENDING'), 'En attente');
      expect(payoutStatusText('PAID'), 'Payé');
      expect(payoutStatusText('FAILED'), 'Échoué');
    });

    test('un versement échoué montre le motif', () {
      final text = payoutDetailsText({
        'status': 'FAILED',
        'provider': 'WAVE',
        'failure_reason': 'Numéro injoignable',
      });
      expect(text, contains('Wave'));
      expect(text, contains('Motif : Numéro injoignable'));
      expect(text, contains('revenu sur votre solde'));
    });

    test('un versement payé montre la référence', () {
      final text = payoutDetailsText({
        'status': 'PAID',
        'provider': 'ORANGE_MONEY',
        'provider_reference': 'OM-123',
      });
      expect(text, contains('Orange Money'));
      expect(text, contains('Référence : OM-123'));
      expect(text, isNot(contains('Motif')));
    });
  });
}
