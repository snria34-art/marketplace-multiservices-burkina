import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart';

void main() {
  test('commande payée mais à régler à la livraison : étape « À payer »', () {
    expect(
      OrderBucket.of({'status': 'PAID', 'awaiting_cash': true}),
      OrderBucket.pay,
    );
  });

  test('commande payée et encaissée : étape « En préparation »', () {
    expect(OrderBucket.of({'status': 'PAID'}), OrderBucket.preparing);
  });
}
