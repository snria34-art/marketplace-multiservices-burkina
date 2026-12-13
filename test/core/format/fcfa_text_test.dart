import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/fcfa_text.dart';

void main() {
  group('fcfaText', () {
    test('sépare les milliers et ajoute FCFA', () {
      expect(fcfaText(3000), '3 000 FCFA');
      expect(fcfaText(4500000), '4 500 000 FCFA');
    });

    test('accepte les décimales renvoyées par la base', () {
      expect(fcfaText('9000.0'), '9 000 FCFA');
      expect(fcfaText(3384.4), '3 384 FCFA');
    });

    test('valeur absente ou invalide : 0 FCFA', () {
      expect(fcfaText(null), '0 FCFA');
      expect(fcfaText('abc'), '0 FCFA');
    });

    test('montant négatif avec le signe moins', () {
      expect(fcfaText(-500), '−500 FCFA');
    });
  });

  group('percentText', () {
    test('pas de décimale inutile', () {
      expect(percentText(3.0), '3');
      expect(percentText('6.00'), '6');
    });

    test('décimale affichée avec une virgule', () {
      expect(percentText(3.5), '3,5');
    });
  });
}
