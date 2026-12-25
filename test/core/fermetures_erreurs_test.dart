import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:marketplace_multiservices_burkina/core/format/error_text.dart';
import 'package:marketplace_multiservices_burkina/core/providers/repository_providers.dart';
import 'package:marketplace_multiservices_burkina/core/widgets/app_back_button.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/settings_page.dart';

/// Messages clairs, pages qu'on peut toujours quitter, réglages ajoutés (25 déc. 2026).
void main() {
  group('messages d’erreur clairs', () {
    test('un code de la base devient une phrase', () {
      const e = PostgrestException(message: 'invalid_status', code: 'P0001');
      expect(friendlyError(e), 'Cette étape n’est plus possible. Actualisez la page.');
    });

    test('aucun texte technique en anglais n’est montré', () {
      const e = PostgrestException(
        message: 'null value in column "x" of relation "orders" violates not-null constraint',
        code: '23502',
      );
      final text = friendlyError(e);
      expect(text, isNot(contains('relation')));
      expect(text, 'Une erreur est survenue. Réessayez dans un instant.');
    });

    test('refus de droits et coupure réseau', () {
      expect(friendlyError(const PostgrestException(message: 'permission denied for function x', code: '42501')),
          'Cette action n’est pas autorisée pour votre compte.');
      expect(friendlyError(Exception('ClientException: Failed host lookup')),
          startsWith('Pas de connexion internet'));
    });

    test('un message déjà en français est gardé', () {
      expect(friendlyError(Exception('Le stock est épuisé.')), 'Le stock est épuisé.');
    });
  });

  test('espaces pro : seulement ceux du compte', () {
    expect(proSpaceTiles(roles: {'CUSTOMER'}), isEmpty);
    final courier = proSpaceTiles(roles: {'CUSTOMER', 'COURIER'}).map((t) => t.$3).toList();
    expect(courier, ['/courier', '/identite']);
    final agent = proSpaceTiles(roles: {}, marketAgent: true).map((t) => t.$3).toList();
    expect(agent, ['/agent-marche', '/identite']);
    final relay = proSpaceTiles(roles: {'CUSTOMER'}, relayOperator: true).map((t) => t.$3).toList();
    expect(relay, ['/relais']);
  });

  test('changer son code personnel : contrôles avant envoi', () {
    expect(newPersonalCodeProblem('123', '482913', '482913'), isNotNull);
    expect(newPersonalCodeProblem('582913', '48291', '48291'), isNotNull);
    expect(newPersonalCodeProblem('582913', '482913', '482914'), isNotNull);
    expect(newPersonalCodeProblem('582913', '582913', '582913'), isNotNull);
    expect(newPersonalCodeProblem('582913', '482913', '482913'), isNull);
  });

  testWidgets('page « connectez-vous » : flèche retour et bouton', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [supabaseProvider.overrideWithValue(null)],
      child: const MaterialApp(
        home: SignInRequiredScaffold(title: 'Mes commandes', message: 'Connectez-vous pour voir vos commandes.'),
      ),
    ));
    expect(find.byType(AppBackButton), findsOneWidget);
    expect(find.text('Se connecter'), findsOneWidget);
  });
}
