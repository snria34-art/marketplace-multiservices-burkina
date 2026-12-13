import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/product_grid.dart';

void main() {
  test('format du nombre de ventes', () {
    expect(formatSoldCount(7), '7');
    expect(formatSoldCount(1234), '1 234');
    expect(formatSoldCount(12500), '12,5 k');
    expect(formatSoldCount(566000), '566 k');
    expect(formatSoldCount(1200000), '1,2 M');
  });

  test('ventes lues depuis les statistiques embarquées', () {
    expect(soldCountOf({'product_sales_stats': {'sold_total': 42}}), 42);
    expect(soldCountOf({'product_sales_stats': [{'sold_total': 3}]}), 3);
    expect(soldCountOf({'product_sales_stats': null}), 0);
    expect(soldCountOf({}), 0);
  });
}
