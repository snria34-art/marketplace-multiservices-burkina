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
}
