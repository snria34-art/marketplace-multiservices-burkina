import 'package:material_ui/material_ui.dart';
import '../../../core/format/fcfa_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/restaurant_repository.dart';
import 'meal_plans_section.dart';

final restaurantRepositoryProvider = Provider<RestaurantRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : RestaurantRepository(client);
});

class RestaurantsPage extends ConsumerStatefulWidget {
  const RestaurantsPage({super.key});

  @override
  ConsumerState<RestaurantsPage> createState() => _RestaurantsPageState();
}

class _RestaurantsPageState extends ConsumerState<RestaurantsPage> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() {
    return ref.read(restaurantRepositoryProvider)?.restaurants() ??
        Future.value(const []);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Restaurants'),
        actions: [
          IconButton(
            tooltip: 'Mes forfaits',
            icon: const Icon(Icons.event_repeat_outlined),
            onPressed: () => context.push('/restaurants/abonnements'),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Text('Erreur : ${snapshot.error}'),
            );
          }

          final restaurants =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (restaurants.isEmpty) {
            return const Center(child: Text('Aucun restaurant disponible.'));
          }

          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: restaurants.length,
            separatorBuilder: (_, _) => const SizedBox(height: 10),
            itemBuilder: (_, index) {
              final restaurant = restaurants[index];
              final shop = restaurant['shops'] is Map
                  ? Map<String, dynamic>.from(restaurant['shops'] as Map)
                  : const <String, dynamic>{};
              final cuisines = restaurant['cuisine_types'];

              final rawMenus = restaurant['restaurant_menus'];
              final menus = rawMenus is List
                  ? rawMenus
                      .whereType<Map>()
                      .map((row) => Map<String, dynamic>.from(row))
                      .toList()
                  : const <Map<String, dynamic>>[];

              return Card(
                child: ExpansionTile(
                  leading: const CircleAvatar(
                    child: Icon(Icons.restaurant_outlined),
                  ),
                  title: Text(
                    shop['name']?.toString() ?? 'Restaurant',
                  ),
                  subtitle: Text(
                    cuisines is List && cuisines.isNotEmpty
                        ? cuisines.join(', ')
                        : 'Cuisine non renseignée',
                  ),
                  children: [
                    MealPlansSection(
                      restaurantId: restaurant['id'].toString(),
                      restaurantName: shop['name']?.toString() ?? 'Restaurant',
                      deliveryAvailable:
                          restaurant['delivery_available'] != false,
                    ),
                    for (final menu in menus) _MenuSection(menu: menu),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _MenuSection extends StatelessWidget {
  const _MenuSection({required this.menu});

  final Map<String, dynamic> menu;

  @override
  Widget build(BuildContext context) {
    final rawItems = menu['restaurant_menu_items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
        : const <Map<String, dynamic>>[];

    return ExpansionTile(
      title: Text(menu['name']?.toString() ?? 'Menu'),
      subtitle: Text(menu['description']?.toString() ?? ''),
      children: [
        for (final item in items)
          ListTile(
            title: Text(item['name']?.toString() ?? 'Plat'),
            subtitle: Text(item['description']?.toString() ?? ''),
            trailing: Text(fcfaText(item['price'])),
            // Fiche du plat : description, puis « Commander ce plat »
            // (nombre de plats et ingrédients).
            onTap: item['product_id'] == null
                ? null
                : () => context.push('/product/${item['product_id']}'),
          ),
      ],
    );
  }
}
