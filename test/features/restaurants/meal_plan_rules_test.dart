import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/restaurants/domain/meal_plan_rules.dart';

void main() {
  test('abonnement : un mois à partir du jour choisi, moins un jour', () {
    expect(
      mealDateKey(mealSubscriptionEnd(DateTime(2026, 1, 15))),
      '2026-02-14',
    );
    expect(
      mealDateKey(mealSubscriptionEnd(DateTime(2026, 12, 15))),
      '2027-01-14',
    );
  });

  test('fin de mois : même règle que la base (31 janvier -> 27 février)', () {
    expect(
      mealDateKey(mealSubscriptionEnd(DateTime(2026, 1, 31))),
      '2026-02-27',
    );
  });

  test('chaque jour de la période est une livraison', () {
    final start = DateTime(2026, 1, 15);
    final days = mealDeliveryDays(start, mealSubscriptionEnd(start));
    expect(days.length, 31);
    expect(mealDateKey(days.first), '2026-01-15');
    expect(mealDateKey(days.last), '2026-02-14');
  });

  test('fenêtre de début : de demain à dans 31 jours, comme la base', () {
    final window = mealStartWindow(DateTime(2026, 12, 14, 9, 30));
    expect(mealDateKey(window.first), '2026-12-15');
    expect(mealDateKey(window.last), '2027-01-14');
  });

  test('montant : forfait seul, ou forfait plus frais par jour', () {
    expect(
      mealSubscriptionTotal(
        pricePerMonth: 30000,
        deliveryFeePerDay: 500,
        delivery: false,
        days: 31,
      ),
      30000,
    );
    expect(
      mealSubscriptionTotal(
        pricePerMonth: 30000,
        deliveryFeePerDay: 500,
        delivery: true,
        days: 31,
      ),
      45500,
    );
  });

  test('créneaux HH:MM valides uniquement', () {
    expect(isValidMealSlot('12:00'), isTrue);
    expect(isValidMealSlot('09:30'), isTrue);
    expect(isValidMealSlot('24:00'), isFalse);
    expect(isValidMealSlot('12h00'), isFalse);
    expect(mealSlotLabel('12:00'), '12h00');
  });

  test('libellés des statuts, des modes et des livraisons', () {
    expect(
      mealSubscriptionStatusLabel('EN_ATTENTE_PAIEMENT'),
      'En attente de paiement',
    );
    expect(mealSubscriptionStatusLabel('ACTIF'), 'Actif');
    expect(mealDeliveryModeLabel('DELIVERY'), 'Livraison');
    expect(mealDeliveryModeLabel('PICKUP'), 'À emporter');
    expect(mealMarkLabel(null, 'DELIVERY'), 'À faire');
    expect(mealMarkLabel('LIVRE', 'DELIVERY'), 'Livré');
    expect(mealMarkLabel('LIVRE', 'PICKUP'), 'Retiré');
    expect(mealMarkLabel('ABSENT', 'PICKUP'), 'Absent');
  });

  test('créneaux d’un forfait : valides, triés, sans doublon', () {
    expect(
      mealSlotsOf(['19:30', 'bof', '12:00', '12:00']),
      ['12:00', '19:30'],
    );
    expect(mealSlotsOf(null), isEmpty);
  });

  test('messages d’erreur en français, premier code précis gagnant', () {
    expect(
      mealErrorMessage(
        'PostgrestException(message: subscription_overlap, code: P0001)',
      ),
      'Vous avez déjà un abonnement à ce forfait sur ces dates.',
    );
    expect(
      mealErrorMessage(
        'PostgrestException(message: subscription_not_pending_or_not_allowed)',
      ),
      'Ce paiement ne peut pas être confirmé.',
    );
    expect(
      mealErrorMessage('PostgrestException(message: not_allowed, code: 42501)'),
      'Action non autorisée.',
    );
    expect(
      mealErrorMessage('erreur inconnue'),
      'Une erreur est survenue. Réessayez.',
    );
  });

  test('dates : clé de base, affichage et lecture', () {
    expect(mealDateKey(DateTime(2026, 12, 5, 23, 59)), '2026-12-05');
    expect(mealDateLabel(DateTime(2026, 12, 5)), '05/12/2026');
    expect(mealDateLabel(null), '-');
    expect(mealDateKey(parseMealDate('2026-12-05')!), '2026-12-05');
    expect(parseMealDate('pas une date'), isNull);
  });

  test('entiers issus de la base', () {
    expect(mealInt(12500), 12500);
    expect(mealInt('12500.0'), 12500);
    expect(mealInt(null), 0);
  });
}
