import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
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

  test('prix de la course affiché', () {
    expect(courierGainLabel({'courier_gain': 500}), 'Gain : 500 FCFA');
    expect(courierGainLabel({'courier_gain': '1250.0'}), 'Gain : 1 250 FCFA');
    expect(courierGainLabel({}), isNull);
  });

  test('numéro Mobile Money', () {
    expect(payoutLabel({'payout_provider': 'ORANGE_MONEY', 'payout_phone': '70000003'}),
        'Orange Money · 70000003');
    expect(payoutLabel({'payout_provider': 'WAVE', 'payout_phone': ''}), isNull);
    expect(payoutLabel({}), isNull);
    expect(courierProfileError('phone_invalid'), 'Numéro de téléphone invalide.');
    expect(courierProfileError('payout_provider_invalid'), contains('Mobile Money'));
  });

  test('un colis rapporté ouvre les commandes de la boutique', () {
    expect(notificationRoute({'type': 'package_returned', 'order_id': 'abc'}), '/seller/orders');
    expect(notificationRoute({'type': 'courier_return_received'}), '/courier');
    expect(notificationRoute({'type': 'courier_mission_cancelled'}), '/courier');
  });
}
