import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/promotions/presentation/festive_page.dart';

void main() {
  test('saison des fêtes : décembre et jusqu’au 10 janvier', () {
    expect(festiveSeasonLabel(DateTime(2026, 12, 22)), isNotNull);
    expect(festiveSeasonLabel(DateTime(2027, 1, 10)), isNotNull);
    expect(festiveSeasonLabel(DateTime(2027, 1, 11)), isNull);
    expect(festiveSeasonLabel(DateTime(2026, 11, 30)), isNull);
  });

  test('prochain Nouvel an', () {
    expect(nextNewYear(DateTime(2026, 12, 22, 23)), DateTime(2027));
  });

  test('libellé du coupon', () {
    expect(festiveCouponLabel({'discount_type': 'PERCENT', 'discount_value': 10, 'min_order_amount': 0}), '−10 %');
    expect(
      festiveCouponLabel({'discount_type': 'FIXED', 'discount_value': 1000.0, 'min_order_amount': 5000}),
      '−1 000 FCFA dès 5 000 FCFA',
    );
  });

  test('heure d’ouverture du coupon', () {
    final now = DateTime(2026, 12, 22, 9, 30);
    expect(festiveCouponStart(DateTime(2026, 12, 22, 9), now), 'Disponible maintenant');
    expect(festiveCouponStart(DateTime(2026, 12, 22, 12), now), 'Disponible à 12 h');
    expect(festiveCouponStart(DateTime(2026, 12, 23, 8, 30), now), 'Disponible demain à 8 h 30');
  });
}
