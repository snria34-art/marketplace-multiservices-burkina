import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/buy_now_sheet.dart';

void main() {
  test('quantité minimale : au moins 1', () {
    expect(buyNowMinQuantity({}), 1);
    expect(buyNowMinQuantity({'min_order_qty': 0}), 1);
    expect(buyNowMinQuantity({'min_order_qty': 3}), 3);
  });

  test('adresse : nom, téléphone et lieu', () {
    final a = {
      'recipient_name': 'Awa',
      'phone': '+22670000001',
      'address_line': 'Près du marché',
      'sector': 'Secteur 15',
      'city': 'Ouagadougou',
    };
    expect(buyNowAddressTitle(a), 'Awa · +22670000001');
    expect(buyNowAddressLine(a), 'Près du marché, Secteur 15, Ouagadougou');
  });

  test('refus du serveur en français', () {
    expect(buyNowErrorText('coupon_expired'), 'Ce code promo a expiré.');
    expect(buyNowErrorText('insufficient_inventory'),
        'Stock insuffisant pour cette quantité.');
    expect(buyNowErrorText('cod_amount_too_high', codMax: 50000),
        contains('50 000'));
  });

  testWidgets('fenêtre : taille, quantité, adresse à ajouter', (tester) async {
    tester.view.physicalSize = const Size(390 * 3, 844 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: BuyNowSheet(
            productId: 'p',
            productName: 'Eau de parfum',
            basePrice: 15000,
            buyOptions: {
              'variants': [
                {'id': 'a', 'name': '35 ml', 'price': 9000, 'available': 5},
                {'id': 'b', 'name': '70 ml', 'price': 15000, 'available': 5},
              ],
            },
          ),
        ),
      ),
    ));
    await tester.pump();
    // Taille au prix de la fiche choisie d'office.
    expect(find.text('Choisi : 70 ml'), findsOneWidget);
    expect(find.text('15 000 FCFA'), findsOneWidget);
    await tester.tap(find.byKey(const Key('buy-now-size-a')));
    await tester.pump();
    expect(find.text('Choisi : 35 ml'), findsOneWidget);
    await tester.tap(find.byTooltip('Plus'));
    await tester.pump();
    expect(find.text('2'), findsOneWidget);
    // Sans adresse : on propose d'en ajouter une.
    expect(find.text('Ajouter une adresse de livraison'), findsOneWidget);
    expect(find.text('Valider la commande'), findsOneWidget);
  });
}
