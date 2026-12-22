import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/friend_payment_share.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart';

void main() {
  group('Compteurs de Moi = liste Mes commandes', () {
    test('une commande à payer à la livraison est rangée dans « À payer »', () {
      final rows = markAwaitingCash([
        {'order_id': 'a', 'status': 'PAID'},
        {'order_id': 'b', 'status': 'PAID'},
      ], ['a']);
      expect(OrderBucket.of(rows[0]), OrderBucket.pay);
      expect(rows[1]['awaiting_cash'], isNull);
    });

    test('sans liste, rien ne change', () {
      final rows = [
        {'order_id': 'a', 'status': 'PAID'},
      ];
      expect(markAwaitingCash(rows, null), same(rows));
      expect(markAwaitingCash(rows, const []), same(rows));
    });
  });

  group('Messages de paiement sans jargon', () {
    test('paiement mobile non configuré', () {
      final text = paymentErrorText(
        Exception('FunctionsHttpException(status: 503, details: {error: cinetpay_not_configured})'),
        action: 'Partage',
      );
      expect(text, contains('paiement mobile'));
      expect(text, isNot(contains('cinetpay')));
      expect(text, isNot(contains('503')));
    });

    test('autre erreur : phrase simple', () {
      final text = paymentErrorText(Exception('boom'), action: 'Paiement');
      expect(text, 'Paiement impossible pour le moment. Réessayez dans quelques minutes.');
    });
  });
}
