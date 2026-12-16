import 'package:material_ui/material_ui.dart';
import '../../../core/format/fcfa_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/restaurant_repository.dart';
import 'meal_plans_section.dart';

// Couleurs neutres des cartes restaurant. Le thème vert (colorSchemeSeed) teintait
// les fonds et les titres déployés, ce qui donnait un rendu acide.
const _ink = Color(0xFF1F2328);
const _muted = Color(0xFF6B7280);
const _soft = Color(0xFFF3F4F6);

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

  Future<void> _addToCart(Map<String, dynamic> item) async {
    final client = ref.read(supabaseProvider);
    final cart = ref.read(cartRepositoryProvider);

    if (client?.auth.currentUser == null || cart == null) {
      if (mounted) context.push('/auth');
      return;
    }

    final productId = item['product_id']?.toString();
    if (productId == null || productId.isEmpty) return;

    final product = item['products'] is Map
        ? Map<String, dynamic>.from(item['products'] as Map)
        : const <String, dynamic>{};
    final rawVariants = product['product_variants'];
    final variants = rawVariants is List
        ? rawVariants
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
        : const <Map<String, dynamic>>[];

    String? variantId;
    if (variants.isNotEmpty) {
      variantId = await showDialog<String>(
        context: context,
        builder: (_) => _RestaurantVariantDialog(variants: variants),
      );
      if (!mounted || variantId == null) return;
    }

    try {
      await cart.addToCart(
        productId: productId,
        variantId: variantId,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Plat ajouté au panier.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Ajout impossible. Vérifiez que le plat et sa variante sont toujours disponibles.',
          ),
        ),
      );
    }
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
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  'Aucun restaurant validé n’est disponible pour le moment.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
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
                color: Colors.white,
                surfaceTintColor: Colors.transparent,
                child: ExpansionTile(
                  textColor: _ink,
                  collapsedTextColor: _ink,
                  iconColor: _muted,
                  collapsedIconColor: _muted,
                  leading: const CircleAvatar(
                    backgroundColor: _soft,
                    foregroundColor: _muted,
                    child: Icon(Icons.restaurant_outlined),
                  ),
                  title: Text(
                    shop['name']?.toString() ?? 'Restaurant',
                  ),
                  subtitle: Text(
                    cuisines is List && cuisines.isNotEmpty
                        ? cuisines.join(', ')
                        : 'Cuisine non renseignée',
                    style: const TextStyle(color: _muted),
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
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: restaurants.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, index) {
                final restaurant = restaurants[index];
                final shop = restaurant['shops'] is Map
                    ? Map<String, dynamic>.from(restaurant['shops'] as Map)
                    : const <String, dynamic>{};
                final cuisines = restaurant['cuisine_types'];
                final acceptingOrders =
                    restaurant['accepting_orders'] != false;
                final deliveryAvailable =
                    restaurant['delivery_available'] == true;
                final canPlaceOrder = acceptingOrders && deliveryAvailable;
                final minimumOrder = num.tryParse(
                      restaurant['minimum_order_amount']?.toString() ?? '',
                    ) ??
                    0;
                final rawReviews = shop['reviews'];
                final reviews = rawReviews is List
                    ? rawReviews.whereType<Map>().toList()
                    : const <Map>[];
                final ratings = reviews
                    .map((review) =>
                        num.tryParse(review['rating']?.toString() ?? ''))
                    .whereType<num>()
                    .toList();
                final averageRating = ratings.isEmpty
                    ? null
                    : ratings.reduce((a, b) => a + b) / ratings.length;
                final menus = (restaurant['restaurant_menus'] is List
                        ? restaurant['restaurant_menus'] as List
                        : const [])
                    .whereType<Map>()
                    .map((row) => Map<String, dynamic>.from(row))
                    .where((menu) => menu['active'] != false)
                    .toList();

                final details = <String>[
                  if (cuisines is List && cuisines.isNotEmpty)
                    cuisines.join(', '),
                  if (restaurant['preparation_time_min'] != null)
                    'Préparation : ${restaurant['preparation_time_min']} min',
                  deliveryAvailable
                      ? 'Livraison disponible'
                      : 'Livraison non proposée',
                  if (minimumOrder > 0)
                    'Minimum : ${minimumOrder.toStringAsFixed(0)} XOF',
                  if (averageRating != null)
                    'Note : ${averageRating.toStringAsFixed(1)}/5 (${ratings.length} avis)',
                  if ((restaurant['opening_hours']?.toString() ?? '').trim().isNotEmpty)
                    'Horaires : ${restaurant['opening_hours']}',
                ];

                return Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListTile(
                        leading: const CircleAvatar(
                          child: Icon(Icons.restaurant_outlined),
                        ),
                        title: Text(
                          shop['name']?.toString() ?? 'Restaurant',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        subtitle: Text(
                          details.isEmpty
                              ? 'Cuisine non renseignée'
                              : details.join(' • '),
                        ),
                        trailing: Icon(
                          canPlaceOrder
                              ? Icons.check_circle_outline
                              : Icons.pause_circle_outline,
                          color: canPlaceOrder
                              ? Colors.green
                              : Theme.of(context).colorScheme.error,
                        ),
                      ),
                      if (!acceptingOrders || !deliveryAvailable)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          child: Text(
                            !acceptingOrders
                                ? 'Ce restaurant ne prend pas de commandes actuellement.'
                                : 'La livraison est momentanément indisponible pour ce restaurant.',
                          ),
                        ),
                      if (menus.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16),
                          child: Text('Aucun menu publié pour le moment.'),
                        )
                      else
                        for (final menu in menus)
                          _MenuSection(
                            menu: menu,
                            acceptingOrders: canPlaceOrder,
                            onAddToCart: _addToCart,
                          ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}

class _MenuSection extends StatelessWidget {
  const _MenuSection({
    required this.menu,
    required this.acceptingOrders,
    required this.onAddToCart,
  });

  final Map<String, dynamic> menu;
  final bool acceptingOrders;
  final Future<void> Function(Map<String, dynamic>) onAddToCart;

  @override
  Widget build(BuildContext context) {
    final rawItems = menu['restaurant_menu_items'];
    final items = rawItems is List
        ? rawItems
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .where((item) => item['active'] != false)
            .toList()
        : const <Map<String, dynamic>>[];

    return ExpansionTile(
      textColor: _ink,
      collapsedTextColor: _ink,
      iconColor: _muted,
      collapsedIconColor: _muted,
      backgroundColor: _soft,
      collapsedBackgroundColor: Colors.white,
      title: Text(menu['name']?.toString() ?? 'Menu'),
      subtitle: Text(
        menu['description']?.toString() ?? '',
        style: const TextStyle(color: _muted),
      ),
      children: [
        if (items.isEmpty)
          const ListTile(title: Text('Aucun plat dans ce menu.')),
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

class _RestaurantVariantDialog extends StatefulWidget {
  const _RestaurantVariantDialog({required this.variants});

  final List<Map<String, dynamic>> variants;

  @override
  State<_RestaurantVariantDialog> createState() =>
      _RestaurantVariantDialogState();
}

class _RestaurantVariantDialogState extends State<_RestaurantVariantDialog> {
  late String _selectedId;

  @override
  void initState() {
    super.initState();
    _selectedId = widget.variants.first['id'].toString();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Choisir une option'),
      content: DropdownButtonFormField<String>(
        initialValue: _selectedId,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Variante'),
        items: [
          for (final variant in widget.variants)
            DropdownMenuItem(
              value: variant['id'].toString(),
              child: Text(
                variant['price'] == null
                    ? (variant['name']?.toString() ?? 'Option')
                    : '${variant['name']?.toString() ?? 'Option'} • ${variant['price']} XOF',
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
        onChanged: (value) {
          if (value != null) setState(() => _selectedId = value);
        },
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _selectedId),
          child: const Text('Ajouter au panier'),
        ),
      ],
    );
  }
}
