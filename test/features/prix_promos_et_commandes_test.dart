import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/admin/presentation/admin_missions_labels.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/models/group_buy_variants.dart';

void main() {
  group('achat groupé : taille ou option', () {
    final options = <String, dynamic>{
      'variants': [
        {'id': 'm', 'name': 'Taille M', 'price': 1500},
        {'id': 'l', 'name': 'Taille L', 'price': '1500.00'},
        {'id': 'xl', 'name': 'Taille XL', 'price': 1800},
        {'name': 'Sans identifiant', 'price': 1500},
      ],
    };

    test('seules les tailles au prix normal sont proposées', () {
      final choices = groupBuyVariantChoices(options, regularPrice: '1500');
      expect(choices.map((v) => v['id']), ['m', 'l']);
    });

    test('sans devis, toutes les tailles sont montrées', () {
      final choices = groupBuyVariantChoices(options);
      expect(choices.map((v) => v['id']), ['m', 'l', 'xl']);
    });

    test('produit sans taille : rien à choisir', () {
      expect(groupBuyVariantChoices(const {}), isEmpty);
      expect(groupBuyVariantChoices(const {'variants': []}), isEmpty);
    });

    test('le message demande une taille ou une option', () {
      expect(groupBuyVariantRequired, 'Choisissez une taille ou une option.');
    });
  });

  test('l’équipe comprend pourquoi un colis ne peut pas être confié', () {
    expect(adminDispatchError(Exception('P0001: cod_not_confirmed')),
        startsWith('En attente de confirmation du client'));
    expect(adminDispatchError(Exception('package_already_assigned')),
        'Ce colis est déjà confié à un livreur.');
    expect(adminDispatchError(Exception('autre chose')), isNull);
  });
}
