import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marketplace_multiservices_burkina/core/providers/repository_providers.dart';
import 'package:marketplace_multiservices_burkina/features/account/presentation/account_page.dart';
import 'package:marketplace_multiservices_burkina/features/checkout/presentation/orders_page.dart';

void main() {
  group('Écran « Moi » façon Pinduoduo', () {
    test('cinq étapes de commande, achat groupé compris', () {
      expect(OrderBucket.mainRow, hasLength(5));
      expect(OrderBucket.mainRow, contains(OrderBucket.group));
      expect(orderBucketRoute(OrderBucket.group), '/group-buy?onglet=mes');
      expect(orderBucketRoute(OrderBucket.pay), '/orders?etape=pay');
      expect(orderBucketRoute(OrderBucket.review), '/orders?etape=review');
    });

    test('deux lignes de cinq icônes, comme le modèle', () {
      final menu = buildAccountMenu();
      expect(menu.shopping.map((s) => s.$2), [
        'Mes coupons',
        'Favoris',
        'Boutiques suivies',
        'Vus récemment',
        'Retours et litiges',
      ]);
      expect(menu.account.map((s) => s.$2), [
        'Mes avantages',
        'Mes adresses',
        'Service client',
        'Messages',
        'Paramètres',
      ]);
      expect(menu.account.firstWhere((s) => s.$2 == 'Service client').$3, '/aide');
      expect(
        menu.shopping.firstWhere((s) => s.$2 == 'Boutiques suivies').$3,
        '/mes-suivis?onglet=boutiques',
      );
    });

    test("aucun raccourci de l'ancien écran n'a disparu", () {
      final routes = buildAccountMenu(
        samples: true,
        resellers: true,
        isAdmin: true,
      ).all.map((s) => s.$3).toSet();
      const before = [
        '/devis',
        '/mes-coupons',
        '/parrainage',
        '/mes-suivis',
        '/vus-recemment',
        '/notifications',
        '/orders?etape=refund',
        '/mes-adresses',
        '/villes',
        '/entreprise-livraison',
        '/avantages',
        '/mes-echantillons',
        '/revendeur',
        '/aide',
        '/messages',
        '/parametres',
        '/admin',
      ];
      for (final route in before) {
        expect(routes, contains(route), reason: route);
      }
    });

    test('pas de doublon', () {
      final all = buildAccountMenu(samples: true, resellers: true).all;
      expect(all.map((s) => s.$3).toSet(), hasLength(all.length));
      expect(all.map((s) => s.$2).toSet(), hasLength(all.length));
    });

    test('vendeur : espace vendeur ; acheteur : rien de vendeur ici', () {
      final seller = buildAccountMenu(isSeller: true).all.map((s) => s.$3);
      expect(seller, contains('/seller'));
      expect(seller, isNot(contains('/partenaire')));
      // « Devenir fournisseur » est passé dans Paramètres.
      final buyer = buildAccountMenu().all.map((s) => s.$3);
      expect(buyer, isNot(contains('/partenaire')));
      expect(buyer, isNot(contains('/seller')));
      expect(buyer, isNot(contains('/admin')));
    });

    test('modules éteints : leurs raccourcis restent cachés', () {
      final routes = buildAccountMenu().all.map((s) => s.$3);
      expect(routes, isNot(contains('/mes-echantillons')));
      expect(routes, isNot(contains('/revendeur')));
    });

    test('ligne sous le nom : numéro, sinon invitation à l’ajouter', () {
      expect(accountContactLine(profilePhone: '+22600000001', email: 'a@b.c'), (
        text: '+22600000001',
        missing: false,
      ));
      expect(accountContactLine(profilePhone: ' ', authPhone: '+22670000000'), (
        text: '+22670000000',
        missing: false,
      ));
      expect(accountContactLine(email: 'a@b.c'), (
        text: 'a@b.c · ajouter mon numéro',
        missing: true,
      ));
      expect(accountContactLine(), (text: 'Ajouter mon numéro', missing: true));
    });

    testWidgets('écran affiché sans débordement sur un téléphone', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(393 * 3, 852 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      // La police de test (carrés) élargit tout le texte : on ne retient que
      // les débordements de cet écran, pas ceux de la barre du bas partagée.
      final errors = <String>[];
      final previous = FlutterError.onError;
      FlutterError.onError = (details) => errors.add(details.toString());
      addTearDown(() => FlutterError.onError = previous);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [supabaseProvider.overrideWithValue(null)],
          child: const MaterialApp(home: AccountPage()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      FlutterError.onError = previous;
      expect(errors.where((e) => e.contains('account_page.dart')), isEmpty);
      expect(find.text('Se connecter'), findsOneWidget);
      expect(
        find.textContaining('Bons de réduction', findRichText: true),
        findsOneWidget,
      );
      expect(find.text('Mes commandes'), findsOneWidget);
      expect(find.text('Achat groupé'), findsOneWidget);
      expect(find.text('Mon portefeuille'), findsOneWidget);
      expect(find.text('Boutiques suivies'), findsOneWidget);
      expect(find.text('Récompense du jour'), findsNothing);
    });

    testWidgets('« Plus de services » plié, ouvert par la flèche', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(393 * 3, 2400 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      final previous = FlutterError.onError;
      FlutterError.onError = (_) {};
      addTearDown(() => FlutterError.onError = previous);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [supabaseProvider.overrideWithValue(null)],
          child: const MaterialApp(home: AccountPage()),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.text('Plus de services'), findsOneWidget);
      expect(find.text('Devis en gros'), findsNothing);
      await tester.tap(find.byIcon(Icons.keyboard_arrow_down));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Devis en gros'), findsOneWidget);
      expect(find.text('Parrainage'), findsOneWidget);
      expect(find.text('Devenir fournisseur'), findsNothing);
      expect(find.text('Tous les modules'), findsNothing);
      expect(find.text('Mon profil'), findsNothing);
      await tester.tap(find.text('Plus de services'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Devis en gros'), findsNothing);
      FlutterError.onError = previous;
    });
  });
}
