import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/shop/presentation/shop_page.dart';

void main() {
  final products = <Map<String, dynamic>>[
    {'id': 'a', 'price': 5000, 'created_at': '2026-12-01', 'product_sales_stats': {'sold_total': 3}},
    {'id': 'b', 'price': 1500, 'created_at': '2026-12-10', 'product_sales_stats': [{'sold_total': 9}]},
    {'id': 'c', 'price': 9000, 'created_at': '2026-12-05', 'product_sales_stats': null},
  ];
  List<String> ids(List<Map<String, dynamic>> l) => [for (final p in l) '${p['id']}'];

  test('tri de la boutique', () {
    expect(ids(sortShopProducts(products, ShopSort.byDefault)), ['a', 'b', 'c']);
    expect(ids(sortShopProducts(products, ShopSort.sales)), ['b', 'a', 'c']);
    expect(ids(sortShopProducts(products, ShopSort.newest)), ['b', 'c', 'a']);
    expect(ids(sortShopProducts(products, ShopSort.priceUp)), ['b', 'a', 'c']);
    expect(ids(sortShopProducts(products, ShopSort.priceDown)), ['c', 'a', 'b']);
  });

  test('panier : seulement les articles de cette boutique', () {
    final summary = shopCartSummary([
      {'product_id': 'a', 'quantity': 2, 'unit_price': 5000},
      {'product_id': 'z', 'quantity': 1, 'unit_price': 700},
    ], {'a', 'b'});
    expect(summary.count, 2);
    expect(summary.total, 10000);
  });
}
