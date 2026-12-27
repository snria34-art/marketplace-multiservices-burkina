import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/weight_text.dart';

void main() {
  test('formatWeight affiche g ou kg', () {
    expect(formatWeight(250), '250 g');
    expect(formatWeight(1000), '1 kg');
    expect(formatWeight(1500), '1,5 kg');
    expect(formatWeight(1250), '1,25 kg');
    expect(formatWeight(null), 'à indiquer');
  });

  test('parseWeightGrams lit g, kg et la virgule', () {
    expect(parseWeightGrams('250', kilos: false), 250);
    expect(parseWeightGrams('1,5', kilos: true), 1500);
    expect(parseWeightGrams('0', kilos: false), isNull);
    expect(parseWeightGrams('', kilos: true), isNull);
    expect(parseWeightGrams('3000', kilos: true), isNull);
  });

  test('lineQuantityLabel garde le poids des articles vendus au kilo', () {
    expect(lineQuantityLabel(3, null), '3');
    expect(lineQuantityLabel(2, 0), '2');
    expect(lineQuantityLabel(1, 500), '500 g');
    expect(lineQuantityLabel(3, 500), '1,5 kg (3 × 500 g)');
    expect(lineQuantityLabel('2', '1000'), '2 kg (2 × 1 kg)');
    expect(lineQuantityLabel(null, 500), '0');
  });

  test('receiptLineLabel ajoute le poids total au reçu', () {
    expect(receiptLineLabel(2, 'Robe', null), '2 × Robe');
    expect(receiptLineLabel(3, 'Tomates', 500), '3 × Tomates (1,5 kg)');
  });
}
