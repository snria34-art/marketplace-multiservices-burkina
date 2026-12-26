import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:marketplace_multiservices_burkina/features/catalog/presentation/widgets/kilo_quantity_bar.dart';
import 'package:marketplace_multiservices_burkina/features/shop/presentation/shop_showcase.dart';

Map<String, dynamic> _meat(String id, {int price = 2500, int grams = 500}) => {
      'id': id,
      'name': 'Viande $id',
      'price': price,
      'weight_grams': grams,
      'categories': {
        'slug': 'epicerie-et-alimentation--viandes-et-poissons',
        'name': 'Viandes et poissons',
      },
    };

void main() {
  group('type de présentoir', () {
    test('selon le type de restaurant', () {
      expect(showcaseKindFor(restaurantType: 'FAST_FOOD'), ShowcaseKind.fastFood);
      expect(showcaseKindFor(restaurantType: 'PIZZERIA'), ShowcaseKind.pizzeria);
      expect(showcaseKindFor(restaurantType: 'TRADITIONAL'), ShowcaseKind.restaurant);
    });

    test('boucherie : nom ou articles de viande', () {
      expect(showcaseKindFor(shopName: 'Boucherie du Centre'), ShowcaseKind.butcher);
      expect(
        showcaseKindFor(shopName: 'Chez Ali', products: [
          _meat('a'),
          _meat('b'),
          {'id': 'c', 'categories': {'slug': 'epicerie-et-alimentation--riz'}},
        ]),
        ShowcaseKind.butcher,
      );
    });

    test('boutique ordinaire : page classique', () {
      expect(
        showcaseKindFor(shopName: 'Électro', products: [
          {'id': 'x', 'categories': {'slug': 'electronique--telephones'}},
        ]),
        isNull,
      );
      expect(showcaseKindFor(), isNull);
    });
  });

  test('prix au kg et quantité en kilos', () {
    expect(pricePerKg(2500, 500), 5000);
    expect(pricePerKg(1800, 250), 7200);
    expect(pricePerKg(1000, null), isNull);
    expect(kiloQuantityLabel(2, 500), '1 kg');
    expect(kiloQuantityLabel(3, 500), '1,5 kg');
    expect(kiloQuantityLabel(1, 250), '250 g');
    expect(isMeatProduct(_meat('a')), isTrue);
  });

  test('badges : remise, meilleure vente, nouveau, populaire', () {
    final now = DateTime(2026, 12, 25);
    expect(
      showcaseBadge({'price': 800, 'compare_at_price': 1000},
              topSeller: true, now: now)!
          .label,
      '−20 %',
    );
    expect(showcaseBadge({'price': 800}, topSeller: true, now: now)!.label,
        'Meilleure vente');
    expect(
      showcaseBadge({'price': 800, 'created_at': '2026-12-20'},
              topSeller: false, now: now)!
          .label,
      'Nouveau',
    );
    expect(
      showcaseBadge({
        'price': 800,
        'created_at': '2026-10-01',
        'product_sales_stats': {'sold_total': 4},
      }, topSeller: false, now: now)!
          .label,
      'Populaire',
    );
    expect(
      showcaseBadge({'price': 800, 'created_at': '2026-10-01'},
          topSeller: false, now: now),
      isNull,
    );
  });

  test('populaires, bannière et plus forte remise', () {
    final products = <Map<String, dynamic>>[
      {'id': 'a', 'price': 1000, 'product_sales_stats': {'sold_total': 2}},
      {'id': 'b', 'price': 900, 'compare_at_price': 1200},
      {'id': 'c', 'price': 1500, 'product_sales_stats': [{'sold_total': 9}]},
    ];
    expect([for (final p in popularProducts(products)) p['id']], ['c', 'a', 'b']);
    expect([for (final p in bannerProducts(products)) p['id']], ['b', 'c', 'a']);
    expect(maxDiscountPercent(products), 25);
    expect(topSellerId(products), 'c');
  });

  test('catégories : menus du restaurant, sinon catégories des articles', () {
    final products = <Map<String, dynamic>>[
      {'id': '1', 'name': 'Burger', 'categories': {'name': 'Plats'}},
      {'id': '2', 'name': 'Jus de bissap', 'categories': {'name': 'Boissons'}},
    ];
    final menus = <Map<String, dynamic>>[
      {
        'name': 'Burgers',
        'restaurant_menu_items': [
          {'product_id': '1', 'active': true},
        ],
      },
      {
        'name': 'Boissons',
        'restaurant_menu_items': [
          {'product_id': '2', 'active': true},
        ],
      },
    ];
    expect([for (final c in showcaseCategories(products, menus: menus)) c.label],
        ['Burgers', 'Boissons']);
    expect([for (final c in showcaseCategories(products)) c.label],
        ['Plats', 'Boissons']);
    expect(showcaseCategories(products.take(1).toList()), isEmpty);

    final drinks = showcaseCategories(products).last;
    expect([for (final p in filterShowcase(products, category: drinks)) p['id']],
        ['2']);
    expect([for (final p in filterShowcase(products, query: 'burg')) p['id']],
        ['1']);
  });

  test('badge vérifiée seulement si la boutique est vérifiée', () {
    expect(shopIsVerified({'verification_status': 'VERIFIED'}), isTrue);
    expect(shopIsVerified({'verification_status': 'PENDING'}), isFalse);
    expect(shopIsVerified({}), isFalse);
  });

  test('horaires', () {
    expect(openingHoursText('11:00:00', '23:30:00'), '11 h – 23 h 30');
    expect(shortCategoryLabel('Volaille (poulets, pintades)'), 'Volaille');
    expect(openingHoursText('00:00:00', '23:59:00'), 'Ouvert 24 h/24');
    expect(openingHoursText(null, '23:00:00'), isNull);
  });

  testWidgets('le présentoir affiche bannière, catégories et cartes',
      (tester) async {
    tester.view.physicalSize = const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final products = <Map<String, dynamic>>[
      {
        'id': '1',
        'name': 'Menu poulet croustillant',
        'description': '6 morceaux, frites et boisson',
        'price': 4500,
        'compare_at_price': 5500,
        'categories': {'name': 'Menus'},
      },
      {
        'id': '2',
        'name': 'Burger maison',
        'price': 2500,
        'product_sales_stats': {'sold_total': 12, 'reviews_count': 3, 'rating_avg': 4.7},
        'categories': {'name': 'Burgers'},
      },
    ];
    final added = <String>[];
    await tester.pumpWidget(ProviderScope(child: MaterialApp(
      home: Scaffold(
        body: ShopShowcaseView(
          kind: ShowcaseKind.fastFood,
          shop: const {'name': 'Snack Démo', 'verification_status': 'VERIFIED'},
          products: products,
          restaurant: const {
            'preparation_time_min': 20,
            'opens_at': '11:00:00',
            'closes_at': '23:00:00',
          },
          imageUrl: (_) => Future.value(null),
          onAdd: (p) async => added.add('${p['id']}'),
          onOpenProduct: (_) {},
          onOpenCart: () {},
          onFollow: () {},
          onChat: () {},
          onRefresh: () async {},
          onShowReviews: () {},
        ),
      ),
    )));
    await tester.pump();

    expect(find.text('Snack Démo'), findsOneWidget);
    expect(find.text('Rechercher un burger, un menu…'), findsOneWidget);
    expect(find.text('PROMOTION'), findsOneWidget);
    expect(find.text('Menus populaires'), findsOneWidget);
    expect(find.text('Tout'), findsOneWidget);
    expect(find.text('Burgers'), findsWidgets);
    expect(find.text('Meilleure vente'), findsWidgets);
    expect(find.text('Prêt en 20 min'), findsOneWidget);
    expect(find.text('Boutique vérifiée'), findsOneWidget);

    await tester.tap(find.byTooltip('Ajouter au panier').first);
    await tester.pump();
    expect(added, isNotEmpty);

    await tester.enterText(find.byType(TextField), 'burger');
    await tester.pump();
    expect(find.text('Menu poulet croustillant'), findsNothing);
  });
}
