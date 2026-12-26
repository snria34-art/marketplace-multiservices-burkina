import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/delivery/data/delivery_repository.dart';
import 'package:marketplace_multiservices_burkina/features/delivery/presentation/delivery_tracking_page.dart';
import 'package:marketplace_multiservices_burkina/features/seller/presentation/seller_products_page.dart';

/// Suivi : le client voit son livreur. Vendeur : modifier, retirer, remettre en vente.
void main() {
  group('suivi : livreur du colis', () {
    test('le livreur accepté est rangé dans son colis', () {
      final packages = [
        <String, dynamic>{'id': 'p1'},
        <String, dynamic>{'id': 'p2'},
      ];
      final couriers = attachDeliveryTracking(packages, [
        {
          'package_id': 'p1',
          'assignment_id': 'a1',
          'assignment_status': 'ACCEPTED',
          'assigned_at': '2026-12-25T10:00:00Z',
          'accepted_at': '2026-12-25T10:05:00Z',
          'courier_id': 'c1',
          'courier_name': 'Issa',
          'courier_phone': '+22670000003',
          'vehicle_type': 'MOTO',
          'plate_number': '11 AB 2233',
        },
      ]);

      expect(couriers, {'c1'});
      expect(deliveryCourierIds(packages), {'c1'});
      expect(deliveryCourierLine(packages[0]), 'Livreur : Issa');
      expect(deliveryVehicleLine(packages[0]), 'Moto · 11 AB 2233');
      expect(deliveryStepTime(packages[0], 'ASSIGNED'), '2026-12-25T10:00:00Z');
      expect((packages[0]['courier'] as Map)['phone'], '+22670000003');

      expect(packages[1]['assignment'], isNull);
      expect(deliveryCourierLine(packages[1]), 'Livreur : en attente d’affectation');
      expect(deliveryVehicleLine(packages[1]), isNull);
    });

    test('sans prénom ni véhicule : « Livreur affecté »', () {
      final packages = [<String, dynamic>{'id': 'p1'}];
      attachDeliveryTracking(packages, [
        {'package_id': 'p1', 'assignment_id': 'a1', 'courier_id': 'c1', 'courier_name': ' '},
      ]);
      expect(deliveryCourierLine(packages[0]), 'Livreur affecté');
      expect(deliveryVehicleLine(packages[0]), isNull);
    });
  });

  group('articles du vendeur', () {
    test('statut en mots simples', () {
      expect(sellerProductStatusLabel('ACTIVE'), 'En vente');
      expect(sellerProductStatusLabel('INACTIVE'), 'Retiré de la vente');
      expect(sellerProductStatusLabel('PENDING_REVIEW'), 'En attente de validation');
    });

    test('messages clairs, sans code technique', () {
      expect(sellerProductError(Exception('personal_code_required')),
          'Saisissez votre code personnel pour changer le prix.');
      expect(sellerProductError(Exception('product_not_validated')),
          'Cet article doit d’abord être validé par l’équipe avant d’être mis en vente.');
      expect(sellerProductError(Exception('product_not_owned')),
          'Vous ne pouvez pas modifier cet article.');
    });
  });
}
