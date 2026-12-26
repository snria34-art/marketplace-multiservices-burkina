import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/format/input_parse.dart';

void main() {
  test('parseFcfa lit les milliers écrits à la burkinabè', () {
    expect(parseFcfa('2500'), 2500);
    expect(parseFcfa('2 500'), 2500);
    expect(parseFcfa('2.500'), 2500);
    expect(parseFcfa('2,500'), 2500);
    expect(parseFcfa('2\u00A0500 F'), 2500);
    expect(parseFcfa('1 250 000 FCFA'), 1250000);
    expect(parseFcfa('2,5'), isNull);
    expect(parseFcfa('abc'), isNull);
    expect(parseFcfa('-100'), isNull);
    expect(parseFcfa('0'), isNull);
    expect(parseFcfa('0', allowZero: true), 0);
    expect(parseFcfa(''), isNull);
  });

  test('parseOptionalFcfa distingue vide et invalide', () {
    expect(parseOptionalFcfa(''), isNull);
    expect(parseOptionalFcfa('5 000'), 5000);
    expect(parseOptionalFcfa('5,5'), -1);
  });

  test('normalizeBurkinaPhone', () {
    expect(normalizeBurkinaPhone('70 12 34 56'), '+22670123456');
    expect(normalizeBurkinaPhone('0022670123456'), '+22670123456');
    expect(normalizeBurkinaPhone('+226 70 12 34 56'), '+22670123456');
    expect(normalizeBurkinaPhone('7012345'), isNull);
  });
}
