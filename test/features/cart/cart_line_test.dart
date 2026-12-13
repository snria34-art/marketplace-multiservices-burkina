import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/cart/domain/cart_line.dart';
import 'package:marketplace_multiservices_burkina/features/restaurants/presentation/seller_restaurant_page.dart';
import 'package:marketplace_multiservices_burkina/features/restaurants/presentation/dish_order_sheet.dart';

void main() {
  final dish = <String, dynamic>{
    'id': 'a',
    'quantity': 2,
    'unit_price': 27500,
    'restaurant': {
      'restaurant': true,
      'choices': ['Poulet', 'Alloco'],
      'extra_per_unit': 800,
      'note': 'Sans piment',
    },
  };
  final plain = <String, dynamic>{'id': 'b', 'quantity': 3, 'unit_price': 1000};

  test('le panier compte les suppléments fixés par le restaurant', () {
    expect(cartLineUnitPrice(dish), 28300);
    expect(cartLineUnitPrice(plain), 1000);
    expect(cartTotal([dish, plain]), 28300 * 2 + 3000);
  });

  test('choix et note visibles', () {
    expect(cartLineChoices(dish), 'Poulet, Alloco');
    expect(cartLineNote(dish), 'Sans piment');
    expect(cartLineIsRestaurant(dish), isTrue);
    expect(cartLineChoices(plain), '');
    expect(cartLineNote(plain), isNull);
  });

  test('ligne de commande vue par le restaurant', () {
    expect(
      orderItemDetails({
        'restaurant_customizations': [
          {'option_name': 'Poulet', 'price_delta': 500},
          {'option_name': 'Alloco', 'price_delta': 300},
        ],
        'kitchen_note': 'Sans piment',
      }),
      '🍽️ Poulet, Alloco\n📝 Sans piment',
    );
    expect(orderItemDetails({'restaurant_customizations': null}), '');
  });

  test('commander à nouveau : message', () {
    expect(reorderMessage(2, 0), '2 articles remis au panier.');
    expect(reorderMessage(1, 1), '1 article remis au panier · 1 indisponible.');
    expect(reorderMessage(0, 2), startsWith('Aucun article'));
  });

  test('horaires et plat du jour', () {
    expect(hoursSummary({'opens_at': '11:00:00', 'closes_at': '22:30:00', 'closed_days': [0]}),
        'Ouvert de 11:00 à 22:30 · fermé : Dim');
    expect(hoursSummary({'closed_days': []}), 'Ouvert toute la journée');
    expect(dishOfDayLabel({'is_dish_of_day': true, 'daily_limit': 20, 'sold_today': 5}), '15/20 portions');
    expect(dishOfDayLabel({'is_dish_of_day': false}), 'Plat du jour');
    expect(restaurantHoursLabel({'opens_at': '08h00', 'closes_at': '22h00'}),
        'Fermé pour le moment · ouvert de 08h00 à 22h00');
  });

  test('case ingrédient : prix du restaurant', () {
    expect(ingredientPriceLabel(0), 'Inclus');
    expect(ingredientPriceLabel(500), '+500 F');
  });
}
