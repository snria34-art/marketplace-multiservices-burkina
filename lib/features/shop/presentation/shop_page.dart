import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../../catalog/presentation/widgets/rating_summary.dart';
import '../../follows/presentation/follows_page.dart'
    show followsRepositoryProvider;
import '../../shop_chat/presentation/shop_chat_pages.dart' show contactShop;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/fcfa_text.dart';
import '../../restaurants/presentation/dish_order_sheet.dart'
    show showDishOrderSheet;
import '../../suppliers/data/suppliers_repository.dart'
    show suppliersSourceProvider;
import '../../suppliers/presentation/supplier_conditions.dart';
import 'shop_showcase.dart';
import 'shop_logo.dart';

/// Page publique d'une boutique : présentation, produits, suivre, écrire.
/// Aucun numéro de téléphone n'est affiché : on écrit à la boutique par la
/// messagerie de la plateforme.
class ShopPage extends ConsumerStatefulWidget {
  const ShopPage({super.key, required this.shopId, this.supplier = false});

  final String shopId;

  /// Ouverte depuis la page Vendeurs (/vendeurs/{id}) : ajoute les
  /// conditions du fournisseur (délai, commande minimum, prix de gros).
  final bool supplier;

  @override
  ConsumerState<ShopPage> createState() => _ShopPageState();
}

num _n(Object? v) => v is num ? v : num.tryParse(v?.toString() ?? '') ?? 0;

Map<String, dynamic> _stats(Map<String, dynamic> p) {
  final raw = p['product_sales_stats'];
  if (raw is Map) return Map<String, dynamic>.from(raw);
  if (raw is List && raw.isNotEmpty && raw.first is Map) {
    return Map<String, dynamic>.from(raw.first as Map);
  }
  return const {};
}

/// Pièces vendues par la boutique (somme des produits).
int shopSoldTotal(List<Map<String, dynamic>> products) =>
    products.fold<int>(0, (sum, p) => sum + _n(_stats(p)['sold_total']).toInt());

/// Nombre d'avis sur l'ensemble des produits.
int shopReviewCount(List<Map<String, dynamic>> products) =>
    products.fold<int>(0, (sum, p) => sum + _n(_stats(p)['reviews_count']).toInt());

/// Note moyenne pondérée par le nombre d'avis ; null s'il n'y en a aucun.
double? shopRating(List<Map<String, dynamic>> products) {
  var total = 0.0;
  var count = 0;
  for (final p in products) {
    final s = _stats(p);
    final c = _n(s['reviews_count']).toInt();
    if (c > 0) {
      total += _n(s['rating_avg']).toDouble() * c;
      count += c;
    }
  }
  return count == 0 ? null : total / count;
}

/// Nombre d'avis de l'en-tête : le résumé serveur couvre toute la boutique ;
/// sans lui, repli sur les articles chargés (au plus 60).
int shopHeaderReviewCount(
    Map<String, dynamic>? summary, List<Map<String, dynamic>> products) {
  if (summary != null && summary.containsKey('reviews_count')) {
    return _n(summary['reviews_count']).toInt();
  }
  return shopReviewCount(products);
}

/// Note de l'en-tête : moyenne serveur de toute la boutique, sinon repli.
double? shopHeaderRating(
    Map<String, dynamic>? summary, List<Map<String, dynamic>> products) {
  if (summary != null && summary.containsKey('reviews_count')) {
    if (_n(summary['reviews_count']).toInt() <= 0) return null;
    final r = summary['rating_avg'];
    return r == null ? null : _n(r).toDouble();
  }
  return shopRating(products);
}

/// Offres limitées : produits en promotion, plus forte remise d'abord.
List<Map<String, dynamic>> shopOffers(List<Map<String, dynamic>> products,
    {int max = 3}) {
  double rate(Map<String, dynamic> p) {
    final old = _n(p['compare_at_price']).toDouble();
    final now = _n(p['price']).toDouble();
    return old > now && old > 0 ? (old - now) / old : 0;
  }

  final promo = products.where((p) => rate(p) > 0).toList()
    ..sort((a, b) => rate(b).compareTo(rate(a)));
  return promo.take(max).toList();
}

/// Produits d'un onglet de la boutique : 0 Accueil (6 nouveautés),
/// 1 Tous les produits, 3 Promotions (plus forte remise d'abord).
List<Map<String, dynamic>> shopTabProducts(List<Map<String, dynamic>> all, int tab) {
  switch (tab) {
    case 0:
      return all.take(6).toList();
    case 3:
      return shopOffers(all, max: all.length);
    default:
      return all;
  }
}

/// Tri de la liste des produits de la boutique (comme Pinduoduo :
/// par défaut, ventes, nouveautés, prix).
enum ShopSort { byDefault, sales, newest, priceUp, priceDown }

const shopSortLabels = {
  ShopSort.byDefault: 'Par défaut',
  ShopSort.sales: 'Ventes',
  ShopSort.newest: 'Nouveautés',
  ShopSort.priceUp: 'Prix ↑',
  ShopSort.priceDown: 'Prix ↓',
};

List<Map<String, dynamic>> sortShopProducts(List<Map<String, dynamic>> products, ShopSort sort) {
  num price(Map<String, dynamic> p) => num.tryParse('${p['price']}') ?? 0;
  num sold(Map<String, dynamic> p) {
    final stats = p['product_sales_stats'];
    final row = stats is List ? (stats.isEmpty ? null : stats.first) : stats;
    return row is Map ? (num.tryParse('${row['sold_total']}') ?? 0) : 0;
  }

  final list = [...products];
  switch (sort) {
    case ShopSort.byDefault:
      return list;
    case ShopSort.sales:
      list.sort((a, b) => sold(b).compareTo(sold(a)));
    case ShopSort.newest:
      list.sort((a, b) => '${b['created_at']}'.compareTo('${a['created_at']}'));
    case ShopSort.priceUp:
      list.sort((a, b) => price(a).compareTo(price(b)));
    case ShopSort.priceDown:
      list.sort((a, b) => price(b).compareTo(price(a)));
  }
  return list;
}

/// Articles de CETTE boutique dans le panier : nombre et total.
({int count, num total}) shopCartSummary(
  List<Map<String, dynamic>> cartItems,
  Set<String> shopProductIds,
) {
  var count = 0;
  num total = 0;
  for (final item in cartItems) {
    if (!shopProductIds.contains('${item['product_id']}')) continue;
    final q = int.tryParse('${item['quantity']}') ?? 0;
    final unit = num.tryParse('${item['unit_price']}') ?? 0;
    count += q;
    total += unit * q;
  }
  return (count: count, total: total);
}

/// La boutique est-elle en vacances à cette date ?
bool shopOnVacation(Object? until, DateTime now) {
  final date = DateTime.tryParse(until?.toString() ?? '');
  return date != null && date.isAfter(now);
}

/// Phrases de confiance affichées sur la vitrine ; une valeur absente n'est pas affichée.
List<String> shopTrustLabels(Map<String, dynamic>? trust) {
  if (trust == null) return const [];
  final out = <String>[];
  final repeat = num.tryParse('${trust['repeat_rate']}');
  if (repeat != null) out.add('Clients qui reviennent : ${repeat.round()} %');
  final reply = num.tryParse('${trust['reply_hours']}');
  if (reply != null) {
    out.add(reply < 1
        ? 'Répond en moins d’1 h'
        : 'Répond en ${reply.round()} h environ');
  }
  final dispute = num.tryParse('${trust['dispute_rate']}');
  if (dispute != null) out.add('Litiges : ${dispute.round()} %');
  return out;
}

class _ShopData {
  const _ShopData(this.shop, this.products, this.following,
      [this.trust, this.reviewSummary, this.restaurant, this.menus = const [],
      this.kind]);
  final Map<String, dynamic>? shop;

  /// Fiche restaurant (type, horaires, préparation), null sinon.
  final Map<String, dynamic>? restaurant;

  /// Menus actifs du restaurant, dans l'ordre choisi par la boutique.
  final List<Map<String, dynamic>> menus;

  /// Présentoir (fast-food, pizzeria, restaurant, boucherie), null sinon.
  final ShowcaseKind? kind;
  final Map<String, dynamic>? trust;

  /// Avis de toute la boutique (shop_review_summary), pas seulement des
  /// articles chargés.
  final Map<String, dynamic>? reviewSummary;
  final List<Map<String, dynamic>> products;
  final bool following;
}

class _ShopPageState extends ConsumerState<ShopPage> {
  late Future<_ShopData> _future;
  Future<Map<String, dynamic>?>? _conditions;
  int _tab = 0;
  ShopSort _sort = ShopSort.byDefault;
  Future<List<Map<String, dynamic>>>? _reviews;
  List<Map<String, dynamic>> _cartItems = const [];

  Future<void> _loadCart() async {
    try {
      final cart = await ref.read(cartRepositoryProvider)?.activeCart();
      final items = (cart?['items'] as List?) ?? const [];
      if (mounted) {
        setState(() => _cartItems = [
              for (final i in items)
                if (i is Map) Map<String, dynamic>.from(i),
            ]);
      }
    } catch (_) {
      // Barre du panier facultative.
    }
  }

  @override
  void initState() {
    super.initState();
    _future = _load();
    _loadCart();
    if (widget.supplier) _conditions = _loadConditions();
  }

  Future<Map<String, dynamic>?> _loadConditions() async {
    try {
      return await ref.read(suppliersSourceProvider)?.conditions(widget.shopId);
    } catch (_) {
      return null;
    }
  }

  Future<_ShopData> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const _ShopData(null, [], false);

    final shop = await client
        .from('shops')
        .select('id,name,description,logo_url,cover_url,address,status,verification_status,handling_hours,vacation_until,vacation_message')
        .eq('id', widget.shopId)
        .maybeSingle();
    if (shop == null) return const _ShopData(null, [], false);

    final rows = await client
        .from('products')
        .select(
          'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
          'group_price,group_target,status,is_expirable,expiry_date,created_at,weight_grams,'
          'shops(name,status),product_images(storage_path,sort_order,alt_text,image_role),'
          'product_sales_stats(sold_total,sold_7d,reviews_count,rating_avg),'
          'categories(slug,name)',
        )
        .eq('shop_id', widget.shopId)
        .eq('status', 'ACTIVE')
        .order('created_at', ascending: false)
        .limit(60);

    var following = false;
    if (client.auth.currentUser != null) {
      try {
        final followed = await ref.read(followsRepositoryProvider)?.followedShops();
        following = (followed ?? const [])
            .any((row) => row['shop_id']?.toString() == widget.shopId);
      } catch (_) {}
    }

    Map<String, dynamic>? trust;
    try {
      final t = await client.rpc('shop_trust_stats', params: {'p_shop_id': widget.shopId});
      if (t is Map) trust = Map<String, dynamic>.from(t);
    } catch (_) {}

    Map<String, dynamic>? reviewSummary;
    try {
      final r = await client.rpc('shop_review_summary', params: {'p_shop_id': widget.shopId});
      if (r is Map) reviewSummary = Map<String, dynamic>.from(r);
    } catch (_) {}

    Map<String, dynamic>? restaurant;
    var menus = const <Map<String, dynamic>>[];
    try {
      final r = await client
          .from('restaurant_profiles')
          .select(
            'id,restaurant_type,preparation_time_min,delivery_available,opens_at,closes_at,'
            'restaurant_menus(id,name,active,sort_order,restaurant_menu_items(product_id,active,sort_order))',
          )
          .eq('shop_id', widget.shopId)
          .maybeSingle();
      if (r != null) {
        restaurant = Map<String, dynamic>.from(r);
        final raw = restaurant['restaurant_menus'];
        menus = [
          if (raw is List)
            for (final m in raw.whereType<Map>())
              if (m['active'] != false) Map<String, dynamic>.from(m),
        ]..sort((a, b) => ((a['sort_order'] as num?) ?? 0)
            .compareTo((b['sort_order'] as num?) ?? 0));
      }
    } catch (_) {}

    final products = [
      for (final r in rows as List) Map<String, dynamic>.from(r as Map)
    ];
    return _ShopData(
      Map<String, dynamic>.from(shop),
      products,
      following,
      trust,
      reviewSummary,
      restaurant,
      menus,
      showcaseKindFor(
        restaurantType: restaurant?['restaurant_type']?.toString(),
        shopName: shop['name']?.toString() ?? '',
        description: shop['description']?.toString() ?? '',
        products: products,
      ),
    );
  }

  /// Bouton « + » du présentoir : un plat à ingrédients ouvre son choix,
  /// un article simple va au panier.
  Future<void> _showcaseAdd(Map<String, dynamic> product) async {
    final client = ref.read(supabaseProvider);
    if (client?.auth.currentUser == null) {
      context.push('/auth');
      return;
    }
    Map<String, dynamic>? dish;
    try {
      final d = await client!
          .rpc('restaurant_dish', params: {'p_product_id': product['id']});
      if (d is Map) dish = Map<String, dynamic>.from(d);
    } catch (_) {}
    if (!mounted) return;
    // Plat de restaurant : même choix que sur la fiche (ingrédients,
    // horaires, portions restantes).
    if (dish != null) {
      await showDishOrderSheet(
        context,
        ref,
        productName: product['name']?.toString() ?? 'Plat',
        basePrice: num.tryParse('${product['price']}') ?? 0,
        dish: dish,
      );
    } else {
      await addProductToCart(context, ref, product);
    }
    await _loadCart();
  }

  void _showReviews() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        builder: (_, controller) => SingleChildScrollView(
          controller: controller,
          child: _ShopReviews(future: _reviews ??= _loadReviews()),
        ),
      ),
    );
  }

  Future<List<Map<String, dynamic>>> _loadReviews() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client
        .from('reviews')
        .select('id,product_id,rating,body,created_at')
        .eq('shop_id', widget.shopId)
        .order('created_at', ascending: false)
        .limit(30);
    return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
  }

  /// Produits montrés selon l'onglet : Accueil = nouveautés, Tous les
  /// produits, Promotions = produits en promotion.
  List<Map<String, dynamic>> _visibleProducts(List<Map<String, dynamic>> all) =>
      _tab == 0 ? shopTabProducts(all, _tab) : sortShopProducts(shopTabProducts(all, _tab), _sort);

  Widget _productGrid(List<Map<String, dynamic>> products, dynamic catalog) {
    return SliverPadding(
      padding: const EdgeInsets.all(6),
      sliver: SliverLayoutBuilder(
        builder: (context, constraints) {
          const gap = 6.0;
          final columns = constraints.crossAxisExtent >= 700 ? 3 : 2;
          final width =
              (constraints.crossAxisExtent - gap * (columns - 1)) / columns;
          return SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              crossAxisSpacing: gap,
              mainAxisSpacing: gap,
              mainAxisExtent: width + 112,
            ),
            delegate: SliverChildBuilderDelegate(
              (context, index) {
                final product = products[index];
                final path = firstProductImagePath(product);
                return ProductTile(
                  product: product,
                  imageUrl: path == null || catalog == null
                      ? Future.value(null)
                      : catalog.productImageUrl(path),
                  onOpen: () => context.push('/product/${product['id']}'),
                  onAdd: () async {
                    await addProductToCart(context, ref, product);
                    _loadCart();
                  },
                );
              },
              childCount: products.length,
            ),
          );
        },
      ),
    );
  }

  bool _loggedIn() {
    if (ref.read(supabaseProvider)?.auth.currentUser != null) return true;
    context.push('/auth');
    return false;
  }

  Future<void> _toggleFollow() async {
    if (!_loggedIn()) return;
    try {
      await ref.read(followsRepositoryProvider)?.toggleShopFollow(widget.shopId);
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Action impossible pour le moment.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = ref.watch(catalogRepositoryProvider);
    return FutureBuilder<_ShopData>(
      future: _future,
      builder: (context, snap) {
        final data = snap.hasError ? null : snap.data;
        final kind = data?.shop == null ? null : data?.kind;
        if (kind != null) {
          return _showcaseScaffold(data!, kind, catalog);
        }
        return Scaffold(
          bottomNavigationBar: _cartBar(),
          appBar: AppBar(title: Text(widget.supplier ? 'Fournisseur' : 'Boutique'), actions: [IconButton(tooltip: 'Rechercher', icon: const Icon(Icons.search), onPressed: () => context.go('/'))]),
          body: FutureBuilder<_ShopData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final data = snapshot.data!;
          final shop = data.shop;
          if (shop == null) {
            return const Center(child: Text('Boutique introuvable.'));
          }
          final name = shop['name']?.toString() ?? 'Boutique';
          final logo = shop['logo_url']?.toString() ?? '';
          final cover = shop['cover_url']?.toString() ?? '';
          final description = shop['description']?.toString() ?? '';
          final address = shop['address']?.toString() ?? '';

          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: CustomScrollView(
              slivers: [
                // Photo de couverture choisie par le vendeur.
                if (cover.trim().isNotEmpty)
                  SliverToBoxAdapter(child: ShopCoverBanner(raw: cover))
                // Fournisseur sans photo de couverture : bandeau aux couleurs
                // de l'App.
                else if (widget.supplier)
                  const SliverToBoxAdapter(child: SupplierDefaultBanner()),
                SliverToBoxAdapter(
                  child: _ShopHeader(
                    name: name,
                    logo: logo,
                    sold: shopSoldTotal(data.products),
                    rating: shopHeaderRating(data.reviewSummary, data.products),
                    reviewsCount: shopHeaderReviewCount(data.reviewSummary, data.products),
                    verified:
                        shop['verification_status']?.toString() == 'VERIFIED',
                    handlingHours: shop['handling_hours'],
                    vacation: shopOnVacation(shop['vacation_until'], DateTime.now())
                        ? (shop['vacation_message']?.toString() ?? 'Boutique en vacances.')
                        : null,
                    description: description,
                    address: address,
                    trustLabels: shopTrustLabels(data.trust),
                    following: data.following,
                    onFollow: _toggleFollow,
                    onChat: () {
                      if (!_loggedIn()) return;
                      contactShop(context, ref,
                          shopId: widget.shopId, shopName: name);
                    },
                  ),
                ),
                if (_conditions != null)
                  SliverToBoxAdapter(
                    child: SupplierConditionsCard(
                      conditions: _conditions!,
                      onContact: () {
                        if (!_loggedIn()) return;
                        contactShop(context, ref,
                            shopId: widget.shopId, shopName: name);
                      },
                    ),
                  ),
                SliverToBoxAdapter(
                  child: _ShopTabs(
                    selected: _tab,
                    reviews: shopHeaderReviewCount(data.reviewSummary, data.products),
                    onSelected: (i) => setState(() {
                      _tab = i;
                      if (i == 2) _reviews ??= _loadReviews();
                    }),
                  ),
                ),
                if (_tab == 0)
                  SliverToBoxAdapter(
                    child: _ShopOffers(
                      offers: shopOffers(data.products),
                      reviews: shopHeaderReviewCount(data.reviewSummary, data.products),
                      imageUrl: (p) {
                        final path = firstProductImagePath(p);
                        return path == null || catalog == null
                            ? Future.value(null)
                            : catalog.productImageUrl(path);
                      },
                    ),
                  ),
                if (_tab == 1 || _tab == 3)
                  SliverToBoxAdapter(
                    child: Container(
                      color: Colors.white,
                      height: 44,
                      child: ListView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        children: [
                          for (final entry in shopSortLabels.entries)
                            Padding(
                              padding: const EdgeInsets.only(right: 6),
                              child: ChoiceChip(
                                label: Text(entry.value),
                                selected: _sort == entry.key,
                                onSelected: (_) => setState(() => _sort = entry.key),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                if (_tab == 2)
                  SliverToBoxAdapter(
                    child: _ShopReviews(future: _reviews ?? _loadReviews()),
                  )
                else ...[
                  if (_visibleProducts(data.products).isEmpty)
                    SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Text(_tab == 3
                            ? 'Aucune promotion pour le moment.'
                            : 'Aucun produit pour le moment.'),
                      ),
                    )
                  else
                    _productGrid(_visibleProducts(data.products), catalog),
                ],
              ],
            ),
          );
        },
      ),
        );
      },
    );
  }

  Widget _cartBar() => FutureBuilder<_ShopData>(
        future: _future,
        builder: (context, snap) {
          final ids = {for (final p in snap.data?.products ?? const <Map<String, dynamic>>[]) '${p['id']}'};
          final summary = shopCartSummary(_cartItems, ids);
          if (summary.count == 0) return const SizedBox.shrink();
          return Material(
            color: Colors.white,
            elevation: 8,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                child: Row(
                  children: [
                    Badge(
                      backgroundColor: AppColors.red,
                      label: Text('${summary.count}'),
                      child: const Icon(Icons.shopping_cart_outlined, size: 28),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'De cette boutique : ${fcfaText(summary.total)}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: AppColors.red),
                      onPressed: () async {
                        await context.push('/cart');
                        _loadCart();
                      },
                      child: const Text('Voir le panier'),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );

  Widget _showcaseScaffold(
      _ShopData data, ShowcaseKind kind, dynamic catalog) {
    final shop = data.shop!;
    final ids = {for (final p in data.products) '${p['id']}'};
    final cart = shopCartSummary(_cartItems, ids);
    final reviews = shopHeaderReviewCount(data.reviewSummary, data.products);
    return Scaffold(
      bottomNavigationBar: _cartBar(),
      body: ShopShowcaseView(
        kind: kind,
        shop: shop,
        products: data.products,
        restaurant: data.restaurant,
        menus: data.menus,
        following: data.following,
        cartCount: cart.count,
        rating: shopHeaderRating(data.reviewSummary, data.products),
        reviewsCount: reviews,
        vacation: shopOnVacation(shop['vacation_until'], DateTime.now())
            ? (shop['vacation_message']?.toString() ?? 'Boutique en vacances.')
            : null,
        imageUrl: (p) {
          final path = firstProductImagePath(p);
          return path == null || catalog == null
              ? Future.value(null)
              : catalog.productImageUrl(path);
        },
        onAdd: _showcaseAdd,
        onOpenProduct: (p) async {
          await context.push('/product/${p['id']}');
          _loadCart();
        },
        onOpenCart: () async {
          await context.push('/cart');
          _loadCart();
        },
        onFollow: _toggleFollow,
        onChat: () {
          if (!_loggedIn()) return;
          contactShop(context, ref,
              shopId: widget.shopId,
              shopName: shop['name']?.toString() ?? 'Boutique');
        },
        onRefresh: () async {
          setState(() {
            _future = _load();
          });
          try {
            await _future;
          } catch (_) {
            // L'écran affiche déjà « Chargement impossible. Réessayer ».
          }
        },
        onShowReviews: _showReviews,
      ),
    );
  }
}

class _ShopHeader extends StatelessWidget {
  const _ShopHeader({
    required this.name,
    required this.logo,
    required this.sold,
    required this.rating,
    required this.reviewsCount,
    required this.verified,
    required this.handlingHours,
    required this.vacation,
    required this.description,
    required this.address,
    required this.trustLabels,
    required this.following,
    required this.onFollow,
    required this.onChat,
  });

  final String name;
  final String logo;
  final int sold;
  final double? rating;
  final int reviewsCount;
  final bool verified;
  final Object? handlingHours;
  final String? vacation;
  final String description;
  final String address;
  final List<String> trustLabels;
  final bool following;
  final VoidCallback onFollow;
  final VoidCallback onChat;

  @override
  Widget build(BuildContext context) {
    const red = AppColors.red;
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 64,
                  height: 64,
                  color: const Color(0xFFF1F1F1),
                  // Logo envoyé depuis l'App : chemin du stockage, lu par URL signée.
                  child: ShopLogoImage(
                    raw: logo,
                    width: 64,
                    height: 64,
                    fallback: const Icon(Icons.storefront_outlined, size: 30),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 18, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 4),
                    Text(
                      sold > 0 ? '$sold pièces vendues' : 'Nouvelle boutique',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12.5, color: AppColors.yellowText),
                    ),
                    const SizedBox(height: 3),
                    RatingSummary(
                      rating: rating,
                      count: reviewsCount,
                      color: red,
                      size: 14,
                      textStyle: const TextStyle(
                          fontSize: 12.5, color: Color(0xFF555555)),
                    ),
                  ],
                ),
              ),
              Column(
                children: [
                  SizedBox(
                    height: 32,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: red,
                          side: const BorderSide(color: red),
                          padding: const EdgeInsets.symmetric(horizontal: 12)),
                      onPressed: onFollow,
                      child: Text(following ? '✓ Suivie' : '+ Suivre'),
                    ),
                  ),
                  const SizedBox(height: 6),
                  SizedBox(
                    height: 32,
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                          foregroundColor: red,
                          side: const BorderSide(color: red),
                          padding: const EdgeInsets.symmetric(horizontal: 10)),
                      onPressed: onChat,
                      icon: const Icon(Icons.chat_bubble_outline, size: 15),
                      label: const Text('Message'),
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F3F5),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(
              children: [
                Icon(verified ? Icons.verified_user : Icons.storefront_outlined,
                    size: 18,
                    color: verified ? AppColors.green : AppColors.textMuted),
                const SizedBox(width: 6),
                Text(verified ? 'Boutique vérifiée' : 'Boutique',
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                const Spacer(),
                if (handlingHours != null)
                  Flexible(
                    child: Text('Préparation : $handlingHours h',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Color(0xFF666666))),
                  ),
              ],
            ),
          ),
          if (trustLabels.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final t in trustLabels)
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEAF6EC),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(t, style: const TextStyle(fontSize: 11.5, color: AppColors.greenDark)),
                    ),
                ],
              ),
            ),
          if (vacation != null)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.yellowSoft,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text('🌴 $vacation', style: const TextStyle(fontSize: 12.5)),
            ),
          if (description.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(description, style: const TextStyle(fontSize: 13)),
          ],
          if (address.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                const Icon(Icons.place_outlined, size: 16),
                const SizedBox(width: 4),
                Expanded(child: Text(address, style: const TextStyle(fontSize: 12.5))),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// « Offres limitées » de la boutique : trois produits en promotion.
class _ShopOffers extends StatelessWidget {
  const _ShopOffers({
    required this.offers,
    required this.reviews,
    required this.imageUrl,
  });

  final List<Map<String, dynamic>> offers;
  final int reviews;
  final Future<String?> Function(Map<String, dynamic>) imageUrl;

  @override
  Widget build(BuildContext context) {
    const red = AppColors.red;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: AppColors.redSoft,
      padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.local_offer, color: red, size: 18),
              const SizedBox(width: 6),
              const Text('Offres limitées',
                  style: TextStyle(color: red, fontWeight: FontWeight.w800, fontSize: 16)),
              const Spacer(),
              if (reviews > 0)
                Text('$reviews avis',
                    style: const TextStyle(fontSize: 12, color: Color(0xFF666666))),
            ],
          ),
          if (offers.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 10),
              child: Text('Pas d’offre en ce moment.',
                  style: TextStyle(fontSize: 12.5, color: Color(0xFF666666))),
            )
          else ...[
            const SizedBox(height: 8),
            Row(
              children: [
                for (final offer in offers)
                  Expanded(
                    child: InkWell(
                      onTap: () => context.push('/product/${offer['id']}'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 3),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AspectRatio(
                              aspectRatio: 1,
                              child: FutureBuilder<String?>(
                                future: imageUrl(offer),
                                builder: (_, img) => ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: img.data == null
                                      ? Container(
                                          color: Colors.white,
                                          alignment: Alignment.center,
                                          child: const Text('🛍️', style: TextStyle(fontSize: 28)))
                                      : Image.network(img.data!, fit: BoxFit.cover, cacheWidth: 800),
                                ),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(offer['name']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13)),
                            Text(fcfaText(offer['price']),
                                style: const TextStyle(
                                    color: red, fontWeight: FontWeight.w800, fontSize: 14)),
                          ],
                        ),
                      ),
                    ),
                  ),
                for (var i = offers.length; i < 3; i++) const Expanded(child: SizedBox()),
              ],
            ),
          ],
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('Tous les produits',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          ),
        ],
      ),
    );
  }
}

class _ShopTabs extends StatelessWidget {
  const _ShopTabs({
    required this.selected,
    required this.reviews,
    required this.onSelected,
  });

  final int selected;
  final int reviews;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final labels = ['Accueil', 'Tous les produits', 'Avis ($reviews)', 'Promotions'];
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      height: 46,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        itemCount: labels.length,
        itemBuilder: (_, i) {
          final active = i == selected;
          return InkWell(
            onTap: () => onSelected(i),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(labels[i],
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: active ? FontWeight.w800 : FontWeight.w400,
                        color: active ? AppColors.red : const Color(0xFF222222),
                      )),
                  const SizedBox(height: 4),
                  Container(
                    height: 3,
                    width: active ? 26 : 0,
                    color: AppColors.red,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ShopReviews extends StatelessWidget {
  const _ShopReviews({required this.future});

  final Future<List<Map<String, dynamic>>> future;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: CircularProgressIndicator()),
          );
        }
        final rows = snap.data ?? const <Map<String, dynamic>>[];
        if (snap.hasError || rows.isEmpty) {
          return const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: Text('Pas encore d’avis.')),
          );
        }
        return Container(
          color: Colors.white,
          child: Column(
            children: [
              for (final r in rows)
                ListTile(
                  title: Row(
                    children: [
                      for (var i = 0; i < 5; i++)
                        Icon(i < _n(r['rating']).round() ? Icons.star : Icons.star_border,
                            size: 15, color: AppColors.red),
                    ],
                  ),
                  subtitle: Text('${r['body'] ?? ''}'),
                  onTap: r['product_id'] == null
                      ? null
                      : () => context.push('/product/${r['product_id']}'),
                ),
            ],
          ),
        );
      },
    );
  }
}
