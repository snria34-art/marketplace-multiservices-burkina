import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/models/delivery_address_format.dart';

void main() {
  test('adresse JSON : champs utiles seulement, sans téléphone ni champs techniques', () {
    final text = deliveryAddressText({
      'id': 'b4892c99-ab7d-437a-8f7b-774df3351c6e',
      'city': 'près de Don Bosco',
      'label': 'maison',
      'phone': '22667729416',
      'region': null,
      'sector': null,
      'latitude': null,
      'province': null,
      'is_default': true,
      'customer_id': '47b690c1-6c15-4136-9534-b5e79ab75d33',
      'address_line': 'secteur 15. ouezzinville',
      'recipient_name': 'karidia Sanou',
    });

    expect(text, 'karidia Sanou\nsecteur 15. ouezzinville\nprès de Don Bosco');
    expect(text, isNot(contains('22667729416')));
    expect(text, isNot(contains('is_default')));
  });

  test('doublons retirés et valeurs vides ignorées', () {
    expect(
      deliveryAddressText({'address_line': 'Rue 12', 'city': 'rue 12', 'sector': '  '}),
      'Rue 12',
    );
  });

  test('adresse absente ou texte simple', () {
    expect(deliveryAddressText(null), '');
    expect(deliveryAddressText('Rue 12, Ouagadougou'), 'Rue 12, Ouagadougou');
  });
}
