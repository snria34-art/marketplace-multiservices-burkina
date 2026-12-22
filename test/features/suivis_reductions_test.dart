import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/data/catalog_repository.dart';
import 'package:marketplace_multiservices_burkina/features/promotions/presentation/promotions_page.dart';

void main() {
  test('Baisses de prix : la plus forte en premier, sans les produits sans baisse', () {
    final ranked = rankPriceDrops([
      {'id': 'a', 'price': 9000, 'compare_at_price': 10000},
      {'id': 'b', 'price': 5000, 'compare_at_price': 10000},
      {'id': 'c', 'price': 4000, 'compare_at_price': null},
      {'id': 'd', 'price': 4000, 'compare_at_price': 3000},
    ]);
    expect(ranked.map((p) => p['id']), ['b', 'a']);
    expect(priceDropOf(ranked.first), 5000);
  });

  test('Boutiques à découvrir : 6 produits au plus, les plus vendus d’abord', () {
    final shops = [
      {'id': 's1', 'name': 'Une'},
      {'id': 's2', 'name': 'Deux'},
      {'id': 's3', 'name': 'Vide'},
    ];
    final products = [
      for (var i = 0; i < 8; i++)
        {
          'id': 'p$i',
          'shop_id': 's1',
          'created_at': '2026-12-0${i + 1}',
          'product_sales_stats': {'sold_total': i == 2 ? 5 : 0},
        },
      {
        'id': 'q1',
        'shop_id': 's2',
        'created_at': '2026-12-01',
        'product_sales_stats': [{'sold_total': 9}],
      },
    ];
    final out = buildShopShowcases(shops, products);
    expect(out.map((s) => s.shop['id']), ['s2', 's1']);
    final s1 = out.last;
    expect(s1.products.length, 6);
    expect(s1.products.first['id'], 'p2');
    expect(s1.products[1]['id'], 'p7');
  });

  test('Rang affiché : 1er, 2e, 3e', () {
    expect([rankLabel(1), rankLabel(2), rankLabel(3)], ['1er', '2e', '3e']);
  });
}
