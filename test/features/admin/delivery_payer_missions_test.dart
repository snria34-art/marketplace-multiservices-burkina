import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_missions_labels.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/delivery_fee_mode.dart';

void main() {
  test('les trois choix de qui paie la livraison sont nommés', () {
    expect(deliveryFeeModes, ['RULES', 'SELLER', 'FREE']);
    expect(deliveryFeeModeTitle('RULES'), 'Le client paie');
    expect(deliveryFeeModeTitle('SELLER'), 'Le fournisseur paie');
    expect(deliveryFeeModeTitle('FREE'), contains('tu paies le livreur'));
    expect(deliveryFeeModeDetail('SELLER'), contains('retenu sur les ventes de la boutique'));
  });

  test('l’équipe voit l’étape et le retard de chaque mission', () {
    expect(adminMissionStatusLabel('ASSIGNED'), 'Confiée, pas encore acceptée');
    expect(adminMissionStatusLabel('IN_TRANSIT'), 'En route vers le client');
    expect(adminMissionLateLabel('NOT_PICKED_UP'), contains('plus de 2 h'));
    expect(adminMissionLateLabel('NOT_DELIVERED'), contains('plus de 3 h'));
    expect(adminMissionLateLabel(null), isNull);
    expect(adminMissionError(Exception('mission_not_takeable')), contains('déjà ramassé'));
  });

  test('les alertes de mission ouvrent la page des livraisons', () {
    expect(notificationRoute({'type': 'admin_mission_late'}), '/admin/livraisons');
    expect(notificationRoute({'type': 'admin_mission_expired'}), '/admin/livraisons');
    expect(notificationRoute({'type': 'courier_mission_late'}), '/courier');
  });
}
