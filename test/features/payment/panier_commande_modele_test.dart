import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/cart/domain/cart_line.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/order_placed_page.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/checkout_page.dart'
    show codNeedsIdentity, codIdentityText;

Map<String, dynamic> _line(String shop, String name, num price, {num? compare, int qty = 1, Map? variant}) => {
      'id': '$shop-$name',
      'product_id': 'p-$name',
      'quantity': qty,
      'unit_price': price,
      'products': {
        'name': name,
        'price': price,
        'compare_at_price': compare,
        'shop_id': shop,
        'shops': {'id': shop, 'name': 'Boutique $shop'},
      },
      'product_variants': variant,
    };

void main() {
  group('Panier par boutique', () {
    test('lignes rangées par boutique, dans l’ordre', () {
      final groups = cartShopGroups([
        _line('A', 'Robe', 5000),
        _line('B', 'Savon', 500),
        _line('A', 'Jupe', 4000),
      ]);
      expect(groups.map((g) => g.shopName), ['Boutique A', 'Boutique B']);
      expect(groups.first.items.map((i) => i['products']['name']), ['Robe', 'Jupe']);
    });

    test('prix barré, pourcentage et économie', () {
      final robe = _line('A', 'Robe', 8700, compare: 10000, qty: 2);
      expect(cartLineComparePrice(robe), 10000);
      expect(cartLineDiscountPercent(robe), 13);
      expect(cartSavings([robe, _line('B', 'Savon', 500)]), 2600);
      // Pas d'ancien prix plus bas que le prix actuel, ni pour une variante à prix propre.
      expect(cartLineComparePrice(_line('A', 'X', 5000, compare: 4000)), isNull);
      expect(cartLineComparePrice(_line('A', 'Y', 5000, compare: 9000, variant: {'name': 'M', 'price': 5500})), isNull);
    });
  });

  group('Paiement à la livraison et pièce d’identité', () {
    test('demandée seulement si le serveur l’exige et qu’elle manque', () {
      expect(codNeedsIdentity({'require_kyc': true, 'identity_verified': false}), isTrue);
      expect(codNeedsIdentity({'require_kyc': true, 'identity_verified': true}), isFalse);
      expect(codNeedsIdentity({'require_kyc': false}), isFalse);
      // Ancien serveur sans le réglage : rien n'est demandé.
      expect(codNeedsIdentity({'enabled': true}), isFalse);
    });

    test('phrase selon l’état de la pièce', () {
      expect(codIdentityText(null), contains('faites vérifier'));
      expect(codIdentityText('PENDING'), contains('en cours de vérification'));
      expect(codIdentityText('REJECTED'), contains('refusée'));
    });
  });

  group('Commande passée', () {
    test('textes', () {
      expect(placedPaymentText('CASH_ON_DELIVERY', 'PROCESSING'), 'À la livraison');
      expect(placedPaymentText('ORANGE_MONEY', 'SUCCEEDED'), 'Orange Money (payé)');
      expect(placedSubtitle(1), contains('La boutique'));
      expect(placedSubtitle(3), contains('Chaque boutique (3)'));
    });

    testWidgets('récapitulatif et boutons', (tester) async {
      tester.view.physicalSize = const Size(1080, 4000);
      tester.view.devicePixelRatio = 2.75;
      addTearDown(tester.view.reset);
      var tracked = false;
      await tester.pumpWidget(ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: OrderPlacedView(
              summary: const OrderPlacedSummary(
                orderId: 'o1',
                orderRef: 'CMD-000012',
                total: 2816025,
                paymentText: 'À la livraison',
                addressText: 'Secteur 15, Ouagadougou',
                shopCount: 2,
                itemCount: 5,
              ),
              onTrack: () => tracked = true,
              onContinue: () {},
            ),
          ),
        ),
      ));
      await tester.pump();
      expect(find.textContaining('Commande passée !', findRichText: true), findsOneWidget);
      expect(find.text('2 816 025 FCFA'), findsOneWidget);
      expect(find.text('CMD-000012'), findsOneWidget);
      expect(find.text('Continuer mes achats'), findsOneWidget);
      await tester.tap(find.byKey(const Key('placed-track')));
      expect(tracked, isTrue);
    });
  });
}
