import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/kyc_page.dart';

void main() {
  test('trois photos : recto, verso, visage', () {
    expect(KycShot.values.map((s) => s.name), ['front', 'back', 'selfie']);
  });

  test('statuts et erreurs en français', () {
    expect(kycStatusLabel(null), 'Non envoyée');
    expect(kycStatusLabel('PENDING'), 'En cours de vérification');
    expect(kycStatusLabel('APPROVED'), contains('vérifiée'));
    expect(kycError('PostgrestException: kyc_photo_missing'), startsWith('Prenez les 3 photos'));
    expect(kycIdTypes.keys, contains('CNIB'));
  });
}
