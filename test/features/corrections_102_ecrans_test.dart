import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/fcfa_text.dart';
import 'package:marketplace_multiservices_burkina/features/ai/presentation/shop_agents_page.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/discovery_pages.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_orders_page.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_shop_page.dart';

void main() {
  group('Agent stock', () {
    final now = DateTime(2026, 12, 20);
    final product = <String, dynamic>{
      'id': 'p1',
      'name': 'Café moulu 500 g',
      'status': 'ACTIVE',
      'inventory': null,
    };

    test('sans conditionnement ni stock : rupture signalée', () {
      final findings = stockAgent([product], now);
      expect(findings.single.title, 'Rupture de stock');
    });

    test('le stock des conditionnements compte : pas de fausse rupture', () {
      final merged = withVariantStock(product, [
        {'quantity': 10, 'reserved_quantity': 2},
        {'quantity': 5, 'reserved_quantity': 0},
      ]);
      expect(stockAgent([merged], now), isEmpty);
    });

    test('conditionnements actifs sans stock : rupture, même si le produit garde un ancien stock', () {
      final old = {...product, 'inventory': {'quantity': 40, 'reserved_quantity': 0}};
      final merged = withVariantStock(old, const [], hasVariants: true);
      expect(stockAgent([merged], now).single.title, 'Rupture de stock');
    });

    test('conditionnements tous vendus : rupture signalée', () {
      final merged = withVariantStock(product, [
        {'quantity': 3, 'reserved_quantity': 3},
      ]);
      expect(stockAgent([merged], now).single.title, 'Rupture de stock');
    });
  });

  test('Ma boutique : la boutique choisie, sinon la première', () {
    final shops = [
      {'id': 'a', 'name': 'Maquis'},
      {'id': 'b', 'name': 'Épicerie'},
    ];
    expect(pickShop(shops, 'b')['name'], 'Épicerie');
    expect(pickShop(shops, null)['name'], 'Maquis');
    expect(pickShop(shops, 'disparue')['name'], 'Maquis');
  });

  test('Commande à payer à la livraison : jamais « Payée » côté fournisseur', () {
    const labels = {'PAID': 'Payée', 'DELIVERED': 'Livrée'};
    expect(
      sellerStatusLabel({'status': 'PAID', 'cod_confirmed': true}, labels),
      'À encaisser à la livraison',
    );
    expect(sellerStatusLabel({'status': 'PAID'}, labels), 'Payée');
    expect(sellerStatusLabel({'status': 'DELIVERED'}, labels), 'Livrée');
  });

  test('Top ventes : seulement les produits déjà vendus', () {
    final items = [
      {'id': '1', 'product_sales_stats': {'sold_total': 0}},
      {'id': '2', 'product_sales_stats': [{'sold_total': 3}]},
      {'id': '3'},
    ];
    expect(onlySold(items).map((p) => p['id']), ['2']);
  });

  test('Montants : FCFA avec l’espace des milliers', () {
    expect(fcfaText('27500'), '27 500 FCFA');
    expect(fcfaText(24000.0), '24 000 FCFA');
    expect(amountText(5000), '5 000');
  });
}
