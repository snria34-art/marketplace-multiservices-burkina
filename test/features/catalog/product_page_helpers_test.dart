import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/product_page.dart';

void main() {
  test('prix dégressifs façon 1688', () {
    final tiers = buyTiers({
      'min_order_qty': 1,
      'tiers': [
        {'min_qty': 5, 'discount_percent': 3},
        {'min_qty': 10, 'discount_percent': 6},
      ],
    }, 10000);
    expect(tiers.map((t) => t.minQty), [1, 5, 10]);
    expect(tiers.map((t) => t.price), [10000, 9700, 9400]);
  });

  test('sans palier : un seul prix', () {
    expect(buyTiers(const {}, 23000).length, 1);
  });

  test('conditionnements', () {
    expect(productVariants({'variants': [{'name': 'Sac 5 kg', 'price': 3600}]}).single['name'], 'Sac 5 kg');
    expect(productVariants(const {}), isEmpty);
  });
}
