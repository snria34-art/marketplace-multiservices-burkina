import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/shop/presentation/shop_page.dart'
    show shopSortProducts;

void main() {
  final products = <Map<String, dynamic>>[
    {
      'id': 'a',
      'price': 5000,
      'product_sales_stats': {'sold_total': 3, 'rating_avg': 4.0},
    },
    {
      'id': 'b',
      'price': 2000,
      'product_sales_stats': {'sold_total': 10, 'rating_avg': 3.5},
    },
    {
      'id': 'c',
      'price': 9000,
      // Les statistiques peuvent arriver sous forme de liste (relation PostgREST).
      'product_sales_stats': [
        {'sold_total': 7, 'rating_avg': 5.0},
      ],
    },
  ];

  List<Object?> ids(List<Map<String, dynamic>> list) =>
      list.map((p) => p['id']).toList();

  test('tri par défaut : ordre d’origine', () {
    expect(ids(shopSortProducts(products, 0)), ['a', 'b', 'c']);
  });

  test('tri par ventes, note, prix croissant et décroissant', () {
    expect(ids(shopSortProducts(products, 1)), ['b', 'c', 'a']);
    expect(ids(shopSortProducts(products, 2)), ['c', 'a', 'b']);
    expect(ids(shopSortProducts(products, 3)), ['b', 'a', 'c']);
    expect(ids(shopSortProducts(products, 4)), ['c', 'a', 'b']);
  });

  test('la liste d’origine n’est pas modifiée par le tri', () {
    shopSortProducts(products, 1);
    expect(ids(products), ['a', 'b', 'c']);
  });

  test('à valeur égale, l’ordre d’origine est conservé', () {
    final ties = <Map<String, dynamic>>[
      {'id': 'x', 'price': 1000, 'product_sales_stats': {'sold_total': 0}},
      {'id': 'y', 'price': 1000, 'product_sales_stats': {'sold_total': 0}},
      {'id': 'z', 'price': 1000, 'product_sales_stats': {'sold_total': 0}},
    ];
    expect(ids(shopSortProducts(ties, 1)), ['x', 'y', 'z']);
    expect(ids(shopSortProducts(ties, 3)), ['x', 'y', 'z']);
  });
}
