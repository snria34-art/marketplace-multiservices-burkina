import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/providers/repository_providers.dart';
import 'package:marketplace_multiservices_burkina/core/widgets/account_session_action_button.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/settings_page.dart';

/// Écran Paramètres : liens qui marchent et bouton de déconnexion lisible.
void main() {
  testWidgets('Paramètres : pas d’« Espace vendeur » sans boutique validée', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [supabaseProvider.overrideWithValue(null)],
      child: const MaterialApp(home: SettingsPage()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Service client'), findsOneWidget);
    expect(find.text('Espace vendeur'), findsNothing);
    expect(find.text('Se connecter'), findsOneWidget);
  });

  testWidgets('le bouton de session peut afficher son texte', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [supabaseProvider.overrideWithValue(null)],
      child: const MaterialApp(home: Scaffold(body: AccountSessionActionButton(showLabel: true))),
    ));
    expect(find.text('Se connecter'), findsOneWidget);
  });
}
