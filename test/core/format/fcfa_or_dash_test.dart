import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/fcfa_text.dart';

void main() {
  test('montant absent : un tiret, jamais un faux 0', () {
    expect(fcfaOrDash(null), '-');
    expect(fcfaOrDash(''), '-');
    expect(fcfaOrDash('   '), '-');
  });

  test('montant présent : même format que fcfaText', () {
    expect(fcfaOrDash(9000), fcfaText(9000));
    expect(fcfaOrDash('12500.0'), fcfaText(12500));
  });

  test('pourcentages : pas de « .0 », virgule pour les décimales', () {
    expect(percentText(3.0), '3');
    expect(percentText(3.5), '3,5');
  });
}
