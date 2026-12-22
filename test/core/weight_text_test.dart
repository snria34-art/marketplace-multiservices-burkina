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
}
