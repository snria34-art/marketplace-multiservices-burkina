import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/quick_buy_panel.dart';

void main() {
  test('achat direct seulement sans prix par quantité ni minimum', () {
    expect(quickBuyFits({'min_order_qty': 1, 'tiers': []}), isTrue);
    expect(quickBuyFits({}), isTrue);
    expect(quickBuyFits({'min_order_qty': 3}), isFalse);
    expect(quickBuyFits({'tiers': [{'min_qty': 5, 'discount_percent': 3}]}), isFalse);
  });

  test('tailles : la première disponible est choisie', () {
    final variants = quickBuyVariants({
      'variants': [
        {'id': 'a', 'name': '35 ml', 'price': 9000, 'available': 0},
        {'id': 'b', 'name': '70 ml', 'price': 15000, 'available': 4},
      ],
    });
    expect(variants.length, 2);
    expect(variantAvailable(variants.first), isFalse);
    expect(firstAvailableVariant(variants)!['id'], 'b');
    final three = quickBuyVariants({
      'variants': [
        {'id': 'a', 'price': 9000, 'available': 3},
        {'id': 'b', 'price': 15000, 'available': 3},
      ],
    });
    expect(firstAvailableVariant(three, basePrice: 15000)!['id'], 'b');
  });

  test('ingrédients ou notes tirés des caractéristiques', () {
    final attrs = [
      {'attribute_name': 'Marque', 'attribute_value': 'Maison'},
      {'attribute_name': 'Ingrédients', 'attribute_value': 'Lait, crème; vanille / fraises'},
    ];
    expect(ingredientChips(attrs), ['Lait', 'Crème', 'Vanille', 'Fraises']);
    expect(ingredientTitle(attrs), 'Ingrédients');
    expect(
      ingredientTitle([
        {'attribute_name': 'Notes de tête', 'attribute_value': 'Jasmin'},
      ]),
      'Notes et arômes',
    );
  });

  test('suppléments d’un plat', () {
    final extras = dishExtras({
      'groups': [
        {
          'name': 'Suppléments',
          'options': [
            {'name': 'Œuf', 'price_delta': 200},
            {'name': 'Salade', 'price_delta': 0},
          ],
        },
      ],
    });
    expect(extras.length, 2);
    expect(extras.first.delta, 200);
  });

  testWidgets('choix de la taille, quantité et total', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: QuickBuyPanel(
              productId: 'p',
              basePrice: 9000,
              options: const {
                'variants': [
                  {'id': 'a', 'name': '35 ml', 'price': 9000, 'available': 5},
                  {'id': 'b', 'name': '70 ml', 'price': 15000, 'available': 5},
                ],
              },
            ),
          ),
        ),
      ),
    ));
    expect(find.text('Choisir la taille'), findsOneWidget);
    expect(find.text('Ajouter · 9 000 FCFA'), findsOneWidget); // prix de la fiche
    await tester.tap(find.text('70 ml · 15 000 F'));
    await tester.pump();
    await tester.tap(find.byTooltip('Plus'));
    await tester.pump();
    expect(find.text('Ajouter · 30 000 FCFA'), findsOneWidget);
  });
}
