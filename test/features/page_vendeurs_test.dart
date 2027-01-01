import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:marketplace_multiservices_burkina/core/format/fcfa_text.dart';
import 'package:marketplace_multiservices_burkina/core/routing/route_access.dart';
import 'package:marketplace_multiservices_burkina/core/widgets/main_bottom_bar.dart';
import 'package:marketplace_multiservices_burkina/features/suppliers/data/suppliers_repository.dart';
import 'package:marketplace_multiservices_burkina/features/suppliers/presentation/supplier_conditions.dart';
import 'package:marketplace_multiservices_burkina/features/suppliers/presentation/suppliers_page.dart';

const _json = {
  'page': 1,
  'limit': 20,
  'total': 2,
  'has_more': false,
  'cities': ['Ouagadougou', 'Bobo-Dioulasso'],
  'families': [
    {'id': 'fam-1', 'name': 'Pagnes, tissus et tenues'},
  ],
  'items': [
    {
      'id': 'shop-1',
      'name': 'Mode & Artisanat',
      'logo_url': null,
      'city': 'Ouagadougou',
      'area': 'Gounghin',
      'main_category': 'Pagnes, tissus et tenues',
      'verified': true,
      'rating_avg': 4.5,
      'reviews_count': 12,
      'years_active': 3,
      'handling_hours': 48,
      'min_order_qty': 2,
      'products': [
        {
          'id': 'p-1',
          'name': 'Panier tressé',
          'price': 4500,
          'min_order_qty': 2,
          'wholesale_min_qty': 10,
          'wholesale_price': 4050,
        },
        {
          'id': 'p-2',
          'name': 'Robe en wax',
          'price': 15000,
          'min_order_qty': 1,
        },
      ],
    },
    {
      'id': 'shop-2',
      'name': 'Électro Bobo',
      'city': 'Bobo-Dioulasso',
      'verified': false,
      'reviews_count': 0,
      'years_active': 0,
      'products': [],
    },
  ],
};

class _FakeSource implements SuppliersSource {
  final queries = <SupplierQuery>[];

  @override
  Future<SupplierPage> list(SupplierQuery query) async {
    queries.add(query);
    if (query.keyword == 'rien') return const SupplierPage();
    return SupplierPage.fromJson(_json);
  }

  @override
  Future<Map<String, dynamic>?> conditions(String shopId) async => null;
}

Future<_FakeSource> _pump(
  WidgetTester tester, {
  Size size = const Size(400, 900),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final source = _FakeSource();
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const SuppliersPage()),
      GoRoute(
        path: '/vendeurs/:id',
        builder: (_, state) =>
            Scaffold(body: Text('Boutique ${state.pathParameters['id']}')),
      ),
      GoRoute(
        path: '/product/:id',
        builder: (_, state) =>
            Scaffold(body: Text('Article ${state.pathParameters['id']}')),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [suppliersSourceProvider.overrideWithValue(source)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return source;
}

void main() {
  group('Données des fournisseurs', () {
    test('lecture de la page renvoyée par list_suppliers', () {
      final page = SupplierPage.fromJson(_json);
      expect(page.total, 2);
      expect(page.cities, ['Ouagadougou', 'Bobo-Dioulasso']);
      expect(page.families.single.name, 'Pagnes, tissus et tenues');
      final s = page.items.first;
      expect(s.verified, isTrue);
      expect(s.rating, 4.5);
      expect(s.products, hasLength(2));
      expect(s.products.first.wholesalePrice, 4050);
      // Sans avis, pas de note affichée.
      expect(page.items.last.rating, isNull);
      expect(page.items.last.minOrderQty, 1);
    });

    test('réponse vide ou illisible : page vide', () {
      expect(SupplierPage.fromJson(null).items, isEmpty);
      expect(SupplierPage.fromJson('x').total, 0);
    });

    test('paramètres envoyés au serveur', () {
      const q = SupplierQuery(
        keyword: '  pagne ',
        city: 'Ouagadougou',
        verifiedOnly: true,
        page: 0,
      );
      expect(q.toParams(), {
        'p_query': 'pagne',
        'p_family_id': null,
        'p_city': 'Ouagadougou',
        'p_verified_only': true,
        'p_page': 1,
        'p_limit': 20,
      });
      expect(const SupplierQuery(keyword: ' ').toParams()['p_query'], isNull);
      expect(q.copyWith(city: null).city, isNull);
      expect(q.copyWith(page: 2).city, 'Ouagadougou');
    });

    test('textes des cartes', () {
      expect(
        supplierPlace('Ouagadougou', 'Gounghin'),
        'Ouagadougou · Gounghin',
      );
      expect(supplierPlace(null, ' '), isNull);
      expect(supplierYearsLabel(0), '1re année');
      expect(supplierYearsLabel(1), '1 an');
      expect(supplierYearsLabel(4), '4 ans');
      expect(moqLabel(1), 'Min. 1 pièce');
      expect(moqLabel(12), 'Min. 12 pièces');
      expect(shippingDelayLabel(24), 'Expédié sous 24 h');
      expect(shippingDelayLabel(48), 'Expédié sous 2 jours');
      expect(shippingDelayLabel(null), isNull);
      const p = SupplierProduct(
        id: 'p',
        name: 'x',
        price: 4500,
        minOrderQty: 1,
        wholesaleMinQty: 10,
        wholesalePrice: 4050,
      );
      expect(wholesaleLabel(p, amountText), '4 050 F dès 10');
      const same = SupplierProduct(
        id: 'p',
        name: 'x',
        price: 4500,
        minOrderQty: 1,
        wholesaleMinQty: 10,
        wholesalePrice: 4500,
      );
      expect(wholesaleLabel(same, amountText), isNull);
    });

    test('conditions du fournisseur', () {
      final rows = supplierConditionRows({
        'handling_hours': 48,
        'min_order_qty': 3,
        'best_discount_percent': 10,
        'wholesale_from_qty': 10,
        'city': 'Ouagadougou',
        'area': 'Gounghin',
        'years_active': 0,
        'verified': false,
      });
      expect(rows.map((r) => '${r.$2} : ${r.$3}'), [
        'Délai d’expédition : Sous 2 jours',
        'Commande minimum : Dès 3 pièces',
        'Prix de gros : Jusqu’à −10 %, dès 10 pièces',
        'Ville : Ouagadougou · Gounghin',
        'Sur l’App : 1re année',
      ]);
      expect(supplierConditionRows(null), isEmpty);
    });

    test('la page Vendeurs est publique', () {
      expect(routeRequiresAuthentication('/vendeurs'), isFalse);
      expect(routeRequiresAuthentication('/vendeurs/abc'), isFalse);
    });
  });

  group('Page Vendeurs', () {
    testWidgets('cartes : logo, nom, badge, ville, note, articles et MOQ', (
      tester,
    ) async {
      await _pump(tester);
      expect(find.text('Vendeurs'), findsWidgets);
      expect(find.text('2 vendeurs'), findsOneWidget);
      expect(find.text('Mode & Artisanat'), findsOneWidget);
      expect(find.text('Vérifié'), findsOneWidget);
      expect(find.text('Ouagadougou · Gounghin'), findsOneWidget);
      expect(find.text('3 ans · Pagnes, tissus et tenues'), findsOneWidget);
      expect(find.text('4 500 F'), findsOneWidget);
      expect(find.text('Min. 2 pièces'), findsOneWidget);
      expect(find.text('4 050 F dès 10'), findsOneWidget);
      expect(find.text('Électro Bobo'), findsOneWidget);
      expect(find.text('1re année'), findsOneWidget);
    });

    testWidgets('une carte ouvre la boutique du vendeur', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('Mode & Artisanat'));
      await tester.pumpAndSettle();
      expect(find.text('Boutique shop-1'), findsOneWidget);
    });

    testWidgets('un article ouvre sa fiche', (tester) async {
      await _pump(tester);
      await tester.tap(find.text('4 500 F'));
      await tester.pumpAndSettle();
      expect(find.text('Article p-1'), findsOneWidget);
    });

    testWidgets('filtres rapides et recherche', (tester) async {
      // Police des tests très large : écran large pour voir toutes les puces.
      final source = await _pump(tester, size: const Size(1600, 900));
      await tester.tap(find.text('Vérifiés uniquement'));
      await tester.pumpAndSettle();
      expect(source.queries.last.verifiedOnly, isTrue);

      await tester.tap(find.widgetWithText(ChoiceChip, 'Ouagadougou'));
      await tester.pumpAndSettle();
      expect(source.queries.last.city, 'Ouagadougou');

      await tester.tap(find.text('Catégorie'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pagnes, tissus et tenues').last);
      await tester.pumpAndSettle();
      expect(source.queries.last.familyId, 'fam-1');
      expect(source.queries.last.city, 'Ouagadougou');

      await tester.enterText(find.byType(TextField), 'rien');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(source.queries.last.keyword, 'rien');
      expect(
        find.text('Aucun vendeur ne correspond à ces filtres.'),
        findsOneWidget,
      );
      await tester.tap(find.text('Effacer les filtres'));
      await tester.pumpAndSettle();
      expect(source.queries.last.hasFilters, isFalse);
      expect(find.text('Mode & Artisanat'), findsOneWidget);
    });

    testWidgets('petit écran : rien ne déborde', (tester) async {
      await _pump(tester, size: const Size(320, 640));
      expect(tester.takeException(), isNull);
      expect(find.text('Mode & Artisanat'), findsOneWidget);
    });
  });

  group('Barre du bas', () {
    testWidgets('six onglets, dont Vendeurs, sans débordement', (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? opened;
      final router = GoRouter(
        routes: [
          GoRoute(
            path: '/',
            builder: (_, _) => const Scaffold(
              bottomNavigationBar: MainBottomBar(current: MainTab.home),
            ),
          ),
          GoRoute(
            path: '/vendeurs',
            builder: (_, _) {
              opened = '/vendeurs';
              return const Scaffold(body: Text('page vendeurs'));
            },
          ),
        ],
      );
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      for (final label in [
        'Accueil',
        'Suivis',
        'BONS',
        'Vendeurs',
        'Messages',
        'Moi',
      ]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Vendeurs'));
      await tester.pumpAndSettle();
      expect(opened, '/vendeurs');
    });
  });
}
