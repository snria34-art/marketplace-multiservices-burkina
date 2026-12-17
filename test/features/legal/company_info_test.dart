import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/legal/legal_texts.dart';

void main() {
  test('no square brackets reach users once the company is filled in', () {
    final text = fillCompanyInfo(kTermsText, const {
      'name': 'Faso Marché',
      'legal_form': 'SARL',
      'capital': 1000000,
      'rccm': 'BF-OUA-01-2026-B12-00001',
      'ifu': '00012345A',
      'address': 'Ouaga 2000, Ouagadougou',
      'email': 'contact@example.com',
      'phone': '+226 70 00 00 00',
    });
    expect(text, contains('Exploitant : Faso Marché, SARL au capital de 1 000 000 FCFA'));
    expect(text, contains('RCCM : BF-OUA-01-2026-B12-00001 — IFU : 00012345A'));
    expect(text.contains('[Raison sociale]'), isFalse);
  });

  test('missing company info shows a neutral line, not placeholders', () {
    final text = fillCompanyInfo(kPrivacyText, const {});
    expect(text.contains('[Raison sociale]'), isFalse);
    expect(text.contains('Délégué à la protection des données : [nom]'), isFalse);
    expect(text, contains('mentions légales en cours de publication'));
  });
}
