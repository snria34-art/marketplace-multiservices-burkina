import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/counter/presentation/counter_page.dart';

void main() {
  group('Caisse : une vente renvoyée garde la même référence', () {
    test('le même panier donne le même contenu, dans n’importe quel ordre', () {
      final a = counterSaleSignature([
        (productId: 'p1', variantId: null, qty: 2),
        (productId: 'p2', variantId: 'v1', qty: 1),
      ], 'CASH', 5000, ' 70000000 ');
      final b = counterSaleSignature([
        (productId: 'p2', variantId: 'v1', qty: 1),
        (productId: 'p1', variantId: null, qty: 2),
      ], 'CASH', 5000, '70000000');
      expect(a, b);
    });

    test('un panier modifié donne un autre contenu', () {
      final base = counterSaleSignature([(productId: 'p1', variantId: null, qty: 2)], 'CASH', null, '');
      expect(counterSaleSignature([(productId: 'p1', variantId: null, qty: 3)], 'CASH', null, ''), isNot(base));
      expect(counterSaleSignature([(productId: 'p1', variantId: null, qty: 2)], 'OTHER', null, ''), isNot(base));
      expect(counterSaleSignature([(productId: 'p1', variantId: null, qty: 2)], 'CASH', 1000, ''), isNot(base));
    });

    test('chaque nouvelle tentative a sa propre référence, assez courte pour le serveur', () {
      final random = Random(1);
      final a = newCounterSaleRef(random);
      final b = newCounterSaleRef(random);
      expect(a, isNot(b));
      expect(a.startsWith('caisse-'), isTrue);
      expect(a.length, lessThanOrEqualTo(80));
    });
  });
}
