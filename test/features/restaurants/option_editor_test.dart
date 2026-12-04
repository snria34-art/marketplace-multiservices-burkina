import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/restaurants/presentation/option_editor.dart';

void main() {
  test('badge du nombre de choix (comme la maquette)', () {
    expect(selectionBadge('MULTIPLE', 1, 2), '1 à 2 choix');
    expect(selectionBadge('MULTIPLE', 1, 3), '1 à 3 choix');
    expect(selectionBadge('MULTIPLE', 0, 5), 'Plusieurs choix');
    expect(selectionBadge('MULTIPLE', 2, 2), '2 choix');
    expect(selectionBadge('SINGLE', 1, 1), '1 choix');
    expect(selectionBadge('SINGLE', 0, 1), 'Facultatif');
  });

  test('emoji de secours', () {
    expect(foodEmoji('Poulet braisé'), '🍗');
    expect(foodEmoji('Sauce arachide'), '🥣');
    expect(foodEmoji('Alloco'), '🍌');
    expect(foodEmoji('Inconnu'), '🍽️');
  });

  test('modèles prêts : prix et limites cohérents', () {
    for (final e in optionPresets.entries) {
      final (type, min, max, options) = e.value;
      expect(min <= max, isTrue, reason: e.key);
      expect(options.length >= max, isTrue, reason: e.key);
      if (type == 'SINGLE') expect(max, 1, reason: e.key);
    }
  });
}
