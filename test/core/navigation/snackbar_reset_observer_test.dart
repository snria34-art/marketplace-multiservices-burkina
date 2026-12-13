import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/navigation/app_navigation.dart';
import 'package:material_ui/material_ui.dart';

/// Une page avec un bouton ; [action] s'exécute au clic.
Widget _app(void Function(BuildContext context) action) => MaterialApp(
      navigatorObservers: [SnackBarResetObserver()],
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () => action(context),
            child: const Text('Ouvrir'),
          ),
        ),
      ),
    );

void _openPage(BuildContext context) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('Autre écran')),
    ),
  );
}

void main() {
  testWidgets('ouvrir une autre page efface le message précédent', (tester) async {
    await tester.pumpWidget(_app((context) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajouté à vos favoris.')),
      );
      _openPage(context);
    }));

    await tester.tap(find.text('Ouvrir'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Autre écran'), findsOneWidget);
    expect(find.text('Ajouté à vos favoris.'), findsNothing);
  });

  testWidgets('un message gardé reste visible sur la page suivante', (tester) async {
    await tester.pumpWidget(_app((context) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vous êtes déconnecté.')),
      );
      SnackBarResetObserver.keepSnackBarsOnNextPage();
      _openPage(context);
    }));

    await tester.tap(find.text('Ouvrir'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    expect(find.text('Autre écran'), findsOneWidget);
    expect(find.text('Vous êtes déconnecté.'), findsOneWidget);
  });
}
