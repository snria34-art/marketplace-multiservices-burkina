import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/address_text.dart';
import 'package:marketplace_multiservices_burkina/core/format/date_text.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/account_page.dart';

void main() {
  test('adresse de livraison lisible, sans identifiants ni coordonnées', () {
    final text = deliveryAddressText({
      'id': 'b2036ee1-2fc1-49b5-9e68-9c63edba3fee',
      'label': 'Maison',
      'recipient_name': 'Awa Démo',
      'phone': '+22600000001',
      'address_line': 'Secteur 15, près du marché',
      'city': 'Ouagadougou',
      'region': null,
      'latitude': 12.3714,
      'longitude': -1.5197,
      'is_default': true,
      'customer_id': '48edf818-ab06-41ab-970a-4ed0f3bef742',
    });
    expect(text, 'Maison\nAwa Démo · +22600000001\nSecteur 15, près du marché\nOuagadougou');
    expect(text, isNot(contains('{')));
    expect(text, isNot(contains('customer_id')));
  });

  test('date lisible en français', () {
    expect(frDateTime(DateTime(2026, 12, 26, 18, 7, 48, 127)), '26/12/2026 à 18 h 07');
    expect(frDateTime('pas une date'), '');
    expect(frDateTime(null), '');
  });

  test('nom du profil : pseudo, sinon prénom et nom', () {
    expect(profileDisplayName({'display_name': 'Awa', 'first_name': 'A', 'last_name': 'B'}), 'Awa');
    expect(profileDisplayName({'display_name': ' ', 'first_name': 'Awa', 'last_name': 'Démo'}), 'Awa Démo');
    expect(profileDisplayName(null), '');
  });
}
