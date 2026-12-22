import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../restaurants/presentation/restaurants_page.dart'
    show restaurantRepositoryProvider;
import 'product_grid.dart' show ProductThumb, firstProductImagePath;
import '../../../../core/theme/app_colors.dart';
import '../../../../core/format/fcfa_text.dart';

/// Un produit est « bientôt périmé » s'il expire dans cette fenêtre.
const expiryWindowDays = 30;

/// Plat en vente : actif dans le menu du restaurant.
bool dishIsAvailable(Map<String, dynamic> dish) => dish['active'] == true;

/// Plats d'un restaurant, tous menus confondus, disponibles d'abord.
List<Map<String, dynamic>> restaurantDishes(Map<String, dynamic> restaurant) {
  final menus = restaurant['restaurant_menus'];
  if (menus is! List) return const [];
  final dishes = <Map<String, dynamic>>[
    for (final menu in menus.whereType<Map>())
      if (menu['restaurant_menu_items'] is List)
        for (final item in (menu['restaurant_menu_items'] as List).whereType<Map>())
          Map<String, dynamic>.from(item),
  ];
  dishes.sort((a, b) {
    final byStock = (dishIsAvailable(b) ? 1 : 0) - (dishIsAvailable(a) ? 1 : 0);
    if (byStock != 0) return byStock;
    return ((a['sort_order'] as num?) ?? 0).compareTo((b['sort_order'] as num?) ?? 0);
  });
  return dishes;
}

/// Restaurants dont la boutique n'est pas suspendue.
bool restaurantIsOpen(Map<String, dynamic> restaurant) {
  final shop = restaurant['shops'];
  if (shop is! Map) return true;
  final status = shop['status']?.toString();
  return status == null || status == 'ACTIVE';
}

/// Jours restants avant la date de péremption (négatif si dépassée).
int? daysUntilExpiry(Object? raw, DateTime now) {
  final date = DateTime.tryParse(raw?.toString() ?? '');
  if (date == null) return null;
  final today = DateTime(now.year, now.month, now.day);
  return DateTime(date.year, date.month, date.day).difference(today).inDays;
}

String expiryLabel(int? days) {
  if (days == null) return '';
  if (days <= 0) return 'Expire aujourd’hui';
  if (days == 1) return 'Expire demain';
  return 'Expire dans $days jours';
}

/// Explication affichée en tête de l'onglet « Bientôt périmés ».
class ExpiryIntro extends StatelessWidget {
  const ExpiryIntro({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEAF7ED),
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        children: [
          Text('🌿', style: TextStyle(fontSize: 22)),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              'Produits dont la date de péremption approche, les plus '
              'proches en premier. Vérifiez la date sur la fiche avant d’acheter.',
              style: TextStyle(fontSize: 12.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Onglet « Restaurants » : chaque restaurant avec ses plats et leur
/// disponibilité.
class RestaurantsFeed extends ConsumerStatefulWidget {
  const RestaurantsFeed({super.key});

  @override
  ConsumerState<RestaurantsFeed> createState() => _RestaurantsFeedState();
}

class _RestaurantsFeedState extends ConsumerState<RestaurantsFeed> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(restaurantRepositoryProvider)?.restaurants() ??
        Future.value(const []);
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Center(
              child: Column(
                children: [
                  const Text('Les restaurants n’ont pas pu être chargés.'),
                  TextButton(
                    onPressed: () => setState(() {
                      _future = ref
                              .read(restaurantRepositoryProvider)
                              ?.restaurants() ??
                          Future.value(const []);
                    }),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
          );
        }
        final restaurants = (snapshot.data ?? const <Map<String, dynamic>>[])
            .where(restaurantIsOpen)
            .toList();
        if (restaurants.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: Text('Aucun restaurant pour le moment.')),
          );
        }
        return Column(
          children: [
            for (final restaurant in restaurants)
              _RestaurantCard(restaurant: restaurant),
          ],
        );
      },
    );
  }
}

class _RestaurantCard extends StatelessWidget {
  const _RestaurantCard({required this.restaurant});

  final Map<String, dynamic> restaurant;

  @override
  Widget build(BuildContext context) {
    final shop = restaurant['shops'] is Map
        ? Map<String, dynamic>.from(restaurant['shops'] as Map)
        : const <String, dynamic>{};
    final cuisines = restaurant['cuisine_types'];
    final prep = restaurant['preparation_time_min'];
    final dishes = restaurantDishes(restaurant);
    final available = dishes.where(dishIsAvailable).length;

    return Card(
      margin: const EdgeInsets.fromLTRB(8, 8, 8, 0),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const CircleAvatar(child: Icon(Icons.restaurant_outlined)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        shop['name']?.toString() ?? 'Restaurant',
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 15,
                        ),
                      ),
                      Text(
                        [
                          if (cuisines is List && cuisines.isNotEmpty)
                            cuisines.join(', '),
                          if (prep != null) '$prep min',
                          '$available plat${available > 1 ? 's' : ''} disponible${available > 1 ? 's' : ''}',
                        ].join(' · '),
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (dishes.isEmpty)
              const Text(
                'Aucun plat au menu pour le moment.',
                style: TextStyle(fontSize: 12.5),
              ),
            for (final dish in dishes.take(5)) _DishRow(dish: dish),
            if (dishes.length > 5)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => context.push('/restaurants'),
                  child: Text('Voir les ${dishes.length} plats'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _DishRow extends StatelessWidget {
  const _DishRow({required this.dish});

  final Map<String, dynamic> dish;

  @override
  Widget build(BuildContext context) {
    final ok = dishIsAvailable(dish);
    final productId = dish['product_id'];
    return InkWell(
      onTap: ok && productId != null
          ? () => context.push('/product/$productId')
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            ProductThumb(
              productId: productId?.toString(),
              imagePath: dish['image_url']?.toString(),
              fallback: Icons.restaurant,
              size: 44,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                dish['name']?.toString() ?? 'Plat',
                style: TextStyle(
                  color: ok ? null : const Color(0xFF9E9E9E),
                  decoration: ok ? null : TextDecoration.lineThrough,
                ),
              ),
            ),
            Text(
              fcfaText(dish['price']),
              style: const TextStyle(
                color: AppColors.red,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: ok ? const Color(0xFFE6F6EA) : const Color(0xFFEEEEEE),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                ok ? 'Disponible' : 'Épuisé',
                style: TextStyle(
                  fontSize: 11,
                  color: ok ? AppColors.green : const Color(0xFF757575),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Bandeau « Bons plans » sous les raccourcis : un bloc titre et quatre
/// produits avec leur photo et leur prix (comme le bandeau de subventions
/// de Pinduoduo). Les produits en promotion passent d'abord.
class HomeDealsStrip extends ConsumerStatefulWidget {
  const HomeDealsStrip({super.key});

  @override
  ConsumerState<HomeDealsStrip> createState() => _HomeDealsStripState();
}

/// Produits en promotion d'abord (prix barré), puis les moins chers.
List<Map<String, dynamic>> pickDeals(List<Map<String, dynamic>> rows, {int max = 4}) {
  num price(Map<String, dynamic> p) => (p['price'] as num?) ?? 0;
  bool promo(Map<String, dynamic> p) {
    final old = p['compare_at_price'];
    return old is num && old > price(p);
  }

  final sorted = [...rows.where((p) => price(p) > 0)]
    ..sort((a, b) {
      final byPromo = (promo(b) ? 1 : 0) - (promo(a) ? 1 : 0);
      return byPromo != 0 ? byPromo : price(a).compareTo(price(b));
    });
  return sorted.take(max).toList();
}

class _HomeDealsStripState extends ConsumerState<HomeDealsStrip> {
  late final Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return const [];
    return pickDeals(await repo.products(limit: 40));
  }

  String? _image(Map<String, dynamic> p) => firstProductImagePath(p);

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(catalogRepositoryProvider);
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        final deals = snapshot.data ?? const <Map<String, dynamic>>[];
        if (deals.isEmpty) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.only(top: 8),
          color: Colors.white,
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          child: Row(
            children: [
              InkWell(
                onTap: () => context.push('/promotions'),
                child: const SizedBox(
                  width: 70,
                  child: Column(
                    children: [
                      Text('🔥', style: TextStyle(fontSize: 26)),
                      Text('Bons plans',
                          style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)),
                      Text('Prix du moment',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 10.5, color: AppColors.green)),
                    ],
                  ),
                ),
              ),
              for (final deal in deals)
                Expanded(
                  child: InkWell(
                    onTap: () => context.push('/product/${deal['id']}'),
                    child: Column(
                      children: [
                        SizedBox(
                          height: 66,
                          width: 66,
                          child: FutureBuilder<String?>(
                            future: _image(deal) == null || repo == null
                                ? Future.value(null)
                                : repo.productImageUrl(_image(deal)!),
                            builder: (_, img) => img.data == null
                                ? const Center(child: Text('🛍️', style: TextStyle(fontSize: 28)))
                                : Image.network(img.data!, fit: BoxFit.cover, cacheWidth: 264),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${amountText(deal['price'])} F',
                          style: const TextStyle(
                            color: AppColors.red,
                            fontWeight: FontWeight.w800,
                            fontSize: 14,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
