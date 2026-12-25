import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:marketplace_multiservices_burkina/core/format/error_text.dart';
import 'package:marketplace_multiservices_burkina/features/cart/domain/cart_line.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/checkout_page.dart';

/// Panier : prix actuels, total exact et messages clairs (25 déc. 2026).
void main() {
  test('le panier montre le prix actuel du produit et signale le changement', () {
    final item = <String, dynamic>{
      'quantity': 2,
      'unit_price': 1000,
      'products': {'name': 'Pagne', 'price': 1200},
    };
    expect(cartLineBasePrice(item), 1200);
    expect(cartLinePriceUpdated(item), isTrue);
    expect(cartTotal([item]), 2400);
  });

  test('le prix de la variante passe avant celui du produit', () {
    final item = <String, dynamic>{
      'quantity': 1,
      'unit_price': 5000,
      'products': {'price': 4000},
      'product_variants': {'name': 'XL', 'price': 5000},
    };
    expect(cartLineBasePrice(item), 5000);
    expect(cartLinePriceUpdated(item), isFalse);
  });

  test('variante sans prix propre : prix du produit', () {
    final item = <String, dynamic>{
      'quantity': 1,
      'unit_price': 4000,
      'products': {'price': 4000},
      'product_variants': {'name': 'M', 'price': null},
    };
    expect(cartLineBasePrice(item), 4000);
    expect(cartLinePriceUpdated(item), isFalse);
  });

  test('plafond du paiement à la livraison : suppléments compris', () {
    // Articles 48 000 + livraison 1 000 : sous le plafond sans les suppléments,
    // au-dessus avec le total exact (2 000 F de suppléments).
    final items = [
      {'quantity': 1, 'unit_price': 48000, 'products': {'shop_id': 'a'}},
    ];
    expect(codBlockReason(items: items, fee: 1000, discount: 0, maxAmount: 50000), isNull);
    expect(
      codBlockReason(items: items, fee: 1000, discount: 0, maxAmount: 50000, total: 51000),
      contains('50000'),
    );
  });

  test('coupon d’une autre boutique : message clair', () {
    expect(
      friendlyError(const PostgrestException(message: 'coupon_not_applicable', code: 'P0001')),
      'Ce code promo ne concerne aucun article de votre panier.',
    );
    expect(
      friendlyError(const PostgrestException(message: 'cod_too_many_open', code: 'P0001')),
      'Vous avez déjà des commandes à payer à la livraison en cours.',
    );
  });
}
