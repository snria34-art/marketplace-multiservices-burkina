import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/checkout_page.dart';

void main() {
  test('Mobile Money pas branché : paiement à la livraison choisi d’office', () {
    expect(defaultCashOnDelivery(mobileMoneyReady: false, codAvailable: true, current: false), isTrue);
  });
  test('Mobile Money branché : le choix du client reste', () {
    expect(defaultCashOnDelivery(mobileMoneyReady: true, codAvailable: true, current: false), isFalse);
    expect(defaultCashOnDelivery(mobileMoneyReady: true, codAvailable: true, current: true), isTrue);
  });
  test('vérification pas encore faite : rien ne change', () {
    expect(defaultCashOnDelivery(mobileMoneyReady: null, codAvailable: true, current: false), isFalse);
  });
  test('paiement à la livraison indisponible : jamais coché', () {
    expect(defaultCashOnDelivery(mobileMoneyReady: false, codAvailable: false, current: true), isFalse);
  });

  test('paiement à la livraison refusé avant la commande : deux boutiques', () {
    final reason = codBlockReason(items: [
      {'quantity': 1, 'unit_price': 1000, 'products': {'shop_id': 'a'}},
      {'quantity': 1, 'unit_price': 1000, 'products': {'shop_id': 'b'}},
    ], fee: 0, discount: 0, maxAmount: 50000);
    expect(reason, contains('une seule boutique'));
  });
  test('paiement à la livraison refusé avant la commande : au-dessus du plafond', () {
    final reason = codBlockReason(items: [
      {'quantity': 2, 'unit_price': 24000, 'products': {'shop_id': 'a'}},
    ], fee: 3000, discount: 0, maxAmount: 50000);
    expect(reason, contains('50000'));
  });
  test('paiement à la livraison accepté : une boutique, sous le plafond', () {
    expect(codBlockReason(items: [
      {'quantity': 1, 'unit_price': 27500, 'products': {'shop_id': 'a'}},
    ], fee: 1000, discount: 500, maxAmount: 50000), isNull);
  });
}
