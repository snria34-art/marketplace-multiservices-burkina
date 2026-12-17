import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/features/providers/data/provider_modules.dart';

void main() {
  test('every provider type opens modules that exist', () {
    for (final type in providerTypeLabels.keys) {
      for (final code in providerModulesForType(type)) {
        expect(providerModules.containsKey(code), isTrue, reason: '$type → $code');
      }
    }
    for (final code in [...providerGeneralModules, ...transportModules]) {
      expect(providerModules.containsKey(code), isTrue, reason: code);
    }
  });

  test('reference and choice fields are complete', () {
    for (final module in providerModules.values) {
      expect(module.fields, isNotEmpty, reason: module.code);
      for (final field in module.fields) {
        if (field.kind == ProviderFieldKind.reference) {
          expect(providerModules.containsKey(field.refModule), isTrue,
              reason: '${module.code}.${field.key}');
        }
        if (field.kind == ProviderFieldKind.choice) {
          expect(field.choices, isNotEmpty, reason: '${module.code}.${field.key}');
        }
      }
    }
  });

  test('server refusals read as plain French', () {
    expect(providerErrorMessage(Exception('personal_code_required')),
        contains('code personnel'));
    expect(providerErrorMessage(Exception('ride_already_taken')),
        contains('autre chauffeur'));
    expect(providerErrorMessage(Exception('price_required')),
        'Un champ obligatoire est vide.');
  });
}
