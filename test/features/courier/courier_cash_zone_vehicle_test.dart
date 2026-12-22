import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/partner_page.dart'
    show courierVehicleNeedsPlate;
import 'package:marketplace_multiservices_burkina/features/courier/presentation/courier_labels.dart';

void main() {
  test('les missions de la zone sont signalées', () {
    expect(zoneRankLabel(2), 'Dans votre secteur');
    expect(zoneRankLabel('1'), 'Dans votre ville');
    expect(zoneRankLabel(0), isNull);
    expect(zoneRankLabel(null), isNull);
  });

  test('argent à remettre : montant, commandes et retard', () {
    expect(cashToRemitText({'amount': 0, 'orders': 0}), isNull);
    expect(
      cashToRemitText({'amount': 5000, 'orders': 1, 'overdue': false}),
      'À remettre à l’équipe : 5 000 FCFA (1 commande payée en espèces).',
    );
    expect(
      cashToRemitText({'amount': '12500.0', 'orders': 3, 'overdue': true}),
      allOf(contains('12 500 FCFA'), contains('3 commandes payées'), contains('plus de 24 h')),
    );
  });

  test('plaque et photo demandées pour moto, tricycle et voiture', () {
    expect(courierVehicleNeedsPlate('MOTO'), isTrue);
    expect(courierVehicleNeedsPlate('voiture'), isTrue);
    expect(courierVehicleNeedsPlate('TRICYCLE'), isTrue);
    expect(courierVehicleNeedsPlate('VELO'), isFalse);
    expect(courierVehicleNeedsPlate('A_PIED'), isFalse);
    expect(courierVehicleNeedsPlate(null), isFalse);
  });
}
