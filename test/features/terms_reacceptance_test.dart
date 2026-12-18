import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:marketplace_multiservices_burkina/features/legal/legal_texts.dart';
import 'package:marketplace_multiservices_burkina/features/legal/presentation/terms_gate.dart';

void main() {
  group('acceptation de la version en cours', () {
    test('un compte sans version ou avec une ancienne version doit accepter', () {
      expect(needsTermsReacceptance(null), isTrue);
      expect(needsTermsReacceptance(const {}), isTrue);
      expect(
        needsTermsReacceptance(const {
          'terms_version': '2026-01-01',
          'rules_version': '2026-01-01',
        }),
        isTrue,
      );
      expect(
        needsTermsReacceptance(const {'terms_version': kTermsVersion}),
        isTrue,
      );
    });

    test('un compte à jour passe sans nouvelle demande', () {
      expect(
        needsTermsReacceptance(const {
          'terms_version': kTermsVersion,
          'rules_version': kRulesVersion,
        }),
        isFalse,
      );
    });

    testWidgets('« Accepter » reste grisé tant que la case n’est pas cochée',
        (tester) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<bool>(
                    context: context,
                    builder: (_) => const TermsReacceptanceDialog(),
                  );
                },
                child: const Text('ouvrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();

      final button = find.byKey(const Key('terms-reaccept-button'));
      expect(tester.widget<FilledButton>(button).onPressed, isNull);

      await tester.tap(find.byKey(const Key('terms-reaccept-checkbox')));
      await tester.pump();
      expect(tester.widget<FilledButton>(button).onPressed, isNotNull);

      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });

    testWidgets('« Plus tard » ne valide pas la commande', (tester) async {
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await showDialog<bool>(
                    context: context,
                    builder: (_) => const TermsReacceptanceDialog(),
                  );
                },
                child: const Text('ouvrir'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('ouvrir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Plus tard'));
      await tester.pumpAndSettle();
      expect(result, isFalse);
    });
  });
}
