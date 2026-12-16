import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/fcfa_text.dart';

void main() {
  group('montants et pourcentages non finis', () {
    test('NaN et infini ne font pas planter le formatage', () {
      expect(fcfaText(double.nan), '0 FCFA');
      expect(fcfaText(double.infinity), '0 FCFA');
      expect(fcfaText(double.negativeInfinity), '0 FCFA');
      expect(percentText(double.nan), '0');
      expect(percentText(double.infinity), '0');
    });
  });
}
