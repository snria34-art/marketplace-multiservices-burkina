// Plantages relevés dans les erreurs de l'App (déc. 2026) : « Using ref when a
// widget is about to or has been unmounted » à la fermeture de Notifications
// et de Messages. Ces écrans ne doivent plus toucher `ref` en se fermant.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:marketplace_multiservices_burkina/core/providers/repository_providers.dart';
import 'package:marketplace_multiservices_burkina/features/messaging/presentation/messages_page.dart';
import 'package:marketplace_multiservices_burkina/features/notifications/presentation/notifications_page.dart';

Future<void> _openThenClose(WidgetTester tester, Widget page) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [supabaseProvider.overrideWithValue(null)],
      child: MaterialApp(home: page),
    ),
  );
  await tester.pump();
  // Remplace l'écran : dispose() est appelé.
  await tester.pumpWidget(
    ProviderScope(
      overrides: [supabaseProvider.overrideWithValue(null)],
      child: const MaterialApp(home: SizedBox()),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('fermer Notifications ne plante pas', (tester) async {
    await _openThenClose(tester, const NotificationsPage());
    expect(tester.takeException(), isNull);
  });

  testWidgets('fermer Messages ne plante pas', (tester) async {
    await _openThenClose(tester, const MessagesPage());
    expect(tester.takeException(), isNull);
  });
}
