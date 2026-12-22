import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/account/seller_request_view.dart';

void main() {
  group('Demande fournisseur : boutons proposés', () {
    test('refusée avec boutique : pas d’accès à l’espace fournisseur', () {
      final view = sellerRequestView(status: 'REJECTED', shops: 1);
      expect(view.label, 'Refusé');
      expect(view.actions, [SellerAction.resend, SellerAction.prepareShop]);
      expect(view.actions, isNot(contains(SellerAction.openSpace)));
      expect(view.hint, contains('renvoyez'));
    });

    test('refusée sans boutique : seulement renvoyer', () {
      expect(sellerRequestView(status: 'REJECTED', shops: 0).actions, [SellerAction.resend]);
    });

    test('en attente avec boutique : voir la boutique, pas l’espace', () {
      final view = sellerRequestView(status: 'PENDING', shops: 1);
      expect(view.label, 'En cours de vérification');
      expect(view.actions, [SellerAction.prepareShop]);
    });

    test('en attente sans boutique : créer la boutique', () {
      expect(sellerRequestView(status: 'UNVERIFIED', shops: 0).actions, [SellerAction.createShop]);
    });

    test('validée avec boutique : espace fournisseur et vendeurs', () {
      final view = sellerRequestView(status: 'VERIFIED', shops: 2);
      expect(view.label, 'Validé');
      expect(view.actions, [SellerAction.openSpace, SellerAction.addStaff]);
    });

    test('validée sans boutique : créer la boutique', () {
      expect(sellerRequestView(status: 'VERIFIED', shops: 0).actions, [SellerAction.createShop]);
    });
  });
}
