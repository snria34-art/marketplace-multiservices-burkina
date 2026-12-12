import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/category_visuals.dart';

void main() {
  test('onglets courts, sans le mot « restaurant »', () {
    expect(shortTypeLabel('epicerie-et-alimentation', 'Épicerie et alimentation'), 'Alimentation');
    expect(shortTypeLabel('hotels-restaurants-et-cafes', 'Hôtels, restaurants et cafés'), 'Cuisine pro');
    expect(shortTypeLabel(null, 'Jardin et piscine'), 'Jardin');
  });

  test('images des sous-catégories', () {
    expect(categoryEmoji('Riz'), '🍚');
    expect(categoryEmoji('Rideaux et tapis'), isNot('💧'));
    expect(categoryEmoji('Chauffe-eau'), '🚿');
    expect(categoryEmoji('Tablettes'), '📲');
    expect(categoryEmoji('Produits laitiers et œufs'), '🥛');
    expect(categoryEmoji('Inconnu', typeSlug: 'mode-et-habillement'), '👗');
  });
}
