import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/order_details_page.dart';

void main() {
  test('« Total payé » seulement après un paiement réussi', () {
    expect(orderTotalLabel('SUCCEEDED'), 'Total payé');
    expect(orderTotalLabel('REFUNDED'), 'Total payé');
    expect(orderTotalLabel('PROCESSING'), 'Total à payer');
    expect(orderTotalLabel('PENDING'), 'Total à payer');
    expect(orderTotalLabel(null), 'Total à payer');
  });

  test('colis payé à la livraison : pas « Paiement confirmé »', () {
    String other(String? s) => 'autre:$s';
    expect(shopGroupStatusLabel('PAID', cod: true, fallback: other), 'À payer à la livraison');
    expect(shopGroupStatusLabel('PAID', cod: false, fallback: other), 'autre:PAID');
    expect(shopGroupStatusLabel('DELIVERED', cod: true, fallback: other), 'autre:DELIVERED');
  });
}
