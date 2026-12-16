import 'dart:async';
import 'package:material_ui/material_ui.dart';
import '../../marketing/presentation/marketing_widgets.dart';
import '../../marketing/presentation/sponsored_feed.dart';
import '../../growth/presentation/growth_pages.dart' show FlashSaleStrip;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/status/feature_flags.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/main_bottom_bar.dart';
import 'widgets/category_visuals.dart';
import '../data/price_filter.dart';
import 'widgets/image_search.dart';
import 'widgets/price_filter_bar.dart';
import 'widgets/home_special_tabs.dart';
import 'widgets/product_grid.dart';

/// Couleurs de l'accueil « vitrine » : rouge pour les prix et l'onglet actif,
/// vert pour les offres spéciales (commande groupée, anti-gaspillage).
class _Palette {
  static const red = Color(0xFFE5322D);
  static const green = Color(0xFF1FA83C);
  static const searchBg = Color(0xFFF1F1F1);
  static const pageBg = Color(0xFFF4F4F4);
  static const textMuted = Color(0xFF8C8C8C);
}

/// Onglet de l'accueil : « Recommandés », un raccourci spécial ou un type
/// de catégorie venant de la base.
class _HomeTab {
  const _HomeTab.recommended()
      : id = null,
        kind = 'recommended',
        label = 'Recommandés',
        route = null,
        highlighted = false,
        icon = null;

  const _HomeTab.type(this.id, this.label)
      : kind = 'type',
        route = null,
        highlighted = false,
        icon = null;

  /// Produits dont la date de péremption approche (anti-gaspillage).
  const _HomeTab.expiry()
      : id = null,
        kind = 'expiry',
        label = 'Bientôt périmés',
        route = null,
        highlighted = true,
        icon = null;

  /// Restaurants et plats encore disponibles.
  const _HomeTab.restaurants()
      : id = null,
        kind = 'restaurants',
        label = 'Restaurants',
        route = null,
        highlighted = true,
        icon = null;

  final String? id;
  final String kind;
  final String label;
  final String? route;
  final bool highlighted;
  final IconData? icon;

  bool get isRecommended => kind == 'recommended';
  bool get isExpiry => kind == 'expiry';
  bool get isRestaurants => kind == 'restaurants';
}

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  static const _pageSize = 24;

  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  late Future<_CatalogMetadata> _metadataFuture;
  List<Map<String, dynamic>> _products = [];
  List<Map<String, dynamic>> _ads = const [];
  _HomeTab _tab = const _HomeTab.recommended();
  String? _selectedCategoryId;
  String _search = '';
  PriceFilter _filter = const PriceFilter();
  bool _showingSimilar = false;
  int _page = 0;
  bool _loadingProducts = false;
  bool _hasMore = true;
  int _productRequestId = 0;
  String? _productsError;
  _CatalogMetadata _metadata = const _CatalogMetadata(types: [], categories: []);

  @override
  void initState() {
    super.initState();
    _metadataFuture = _loadMetadata();
    _scrollController.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<_CatalogMetadata> _loadMetadata() async {
    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) {
      return const _CatalogMetadata(types: [], categories: []);
    }

    final results = await Future.wait([
      repo.categoryTypes(),
      repo.categories(),
    ]);
    _metadata = _CatalogMetadata(types: results[0], categories: results[1]);
    try {
      if (_flags.isOn('sponsored_ads')) {
        final ads = await repo.sponsored(limit: 6);
        if (mounted) setState(() => _ads = ads);
        unawaited(repo.recordAdEvents(
            [for (final a in ads) '${a['id']}'], 'impression'));
      }
    } catch (_) {}
    await _loadProducts(reset: true);
    return _metadata;
  }

  _HomeTab _typeTab(Map<String, dynamic> type) => _HomeTab.type(
        type['id']?.toString(),
        shortTypeLabel(
          type['slug']?.toString(),
          type['name']?.toString() ?? '',
        ),
      );

  /// Tous les types, dans l'ordre de la base (pour « Tous les rayons »).
  List<_HomeTab> get _allTypeTabs => [
        for (final type in _metadata.types) _typeTab(type),
      ];

  /// Les ~20 onglets de la barre d'accueil (comme Pinduoduo) ; les autres
  /// familles restent accessibles par « Tous les rayons ».
  FeatureFlags get _flags =>
      ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;

  List<_HomeTab> get _tabs {
    final bySlug = {
      for (final type in _metadata.types) type['slug']?.toString(): type,
    };
    return [
      const _HomeTab.recommended(),
      if (_flags.isOn('expiry_tab')) const _HomeTab.expiry(),
      if (_flags.isOn('restaurants')) const _HomeTab.restaurants(),
      for (final slug in homeStripSlugs)
        if (bySlug[slug] != null) _typeTab(bySlug[slug]!),
    ];
  }

  List<Map<String, dynamic>> get _tabCategories {
    final typeId = _tab.id;
    if (typeId == null) return const [];
    return _metadata.categories
        .where((item) => item['category_type_id']?.toString() == typeId)
        .toList();
  }

  Future<void> _loadProducts({required bool reset}) async {
    if (!reset && (_loadingProducts || !_hasMore)) return;

    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;

    // L'onglet Restaurants a son propre flux (plats), pas de grille produits.
    if (_tab.isRestaurants) {
      if (mounted) setState(() => _products = const []);
      return;
    }

    if (reset) {
      _page = 0;
      _hasMore = true;
      _productsError = null;
    }

    final requestId = ++_productRequestId;
    if (mounted) setState(() => _loadingProducts = true);

    try {
      final rows = await repo.products(
        categoryId: _selectedCategoryId,
        // Onglet d'un type : produits de toutes ses catégories.
        categoryIds: _selectedCategoryId == null && _tab.id != null
            ? _tabCategories.map((c) => c['id'].toString())
            : null,
        search: _search,
        filter: _filter,
        expiringWithinDays: _tab.isExpiry ? expiryWindowDays : null,
        offset: _page * _pageSize,
        limit: _pageSize,
      );

      if (!mounted || requestId != _productRequestId) return;

      // Rien ne correspond à la recherche : on propose des articles proches.
      if (reset && rows.isEmpty && _search.isNotEmpty) {
        final similar = await repo.similarProducts(_search);
        if (!mounted || requestId != _productRequestId) return;
        setState(() {
          _products = similar;
          _showingSimilar = similar.isNotEmpty;
          _hasMore = false;
          _productsError = null;
        });
        return;
      }

      setState(() {
        _showingSimilar = false;
        _products = reset ? rows : [..._products, ...rows];
        _hasMore = rows.length == _pageSize;
        if (_hasMore) _page++;
        _productsError = null;
      });
    } catch (error) {
      if (!mounted || requestId != _productRequestId) return;
      setState(() => _productsError = error.toString());
    } finally {
      if (mounted && requestId == _productRequestId) {
        setState(() => _loadingProducts = false);
      }
    }
  }

  void _setFilter(PriceFilter f) {
    setState(() => _filter = f);
    _loadProducts(reset: true);
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.extentAfter < 700) {
      _loadProducts(reset: false);
    }
  }

  void _selectTab(_HomeTab tab) {
    if (tab.route != null) {
      context.push(tab.route!);
      return;
    }
    setState(() {
      _tab = tab;
      _selectedCategoryId = null;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _loadProducts(reset: true);
  }

  void _selectCategory(String? categoryId) {
    setState(() => _selectedCategoryId = categoryId);
    _loadProducts(reset: true);
  }

  void _applySearch(String value) {
    setState(() => _search = value.trim());
    if (_search.isNotEmpty) {
      // Recherches récentes / populaires.
      ref.read(catalogRepositoryProvider)?.logSearch(_search);
    }
    _loadProducts(reset: true);
  }

  void _openAccountMenu() {
    final client = ref.read(supabaseProvider);
    final signedIn = client?.auth.currentUser != null;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ListTile(
              leading: CircleAvatar(child: Icon(Icons.person_outline)),
              title: Text('Votre espace'),
              subtitle: Text('Commandes, favoris et services'),
            ),
            ListTile(
              leading: const Icon(Icons.receipt_long_outlined),
              title: const Text('Mes commandes'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/orders');
              },
            ),
            ListTile(
              leading: const Icon(Icons.favorite_border),
              title: const Text('Favoris et boutiques suivies'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/follows');
              },
            ),
            ListTile(
              leading: const Icon(Icons.chat_bubble_outline),
              title: const Text('Messagerie'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/messages');
              },
            ),
            ListTile(
              leading: const Icon(Icons.storefront_outlined),
              title: const Text('Espace vendeur'),
              onTap: () {
                Navigator.of(sheetContext).pop();
                context.push('/seller');
              },
            ),
            if (!signedIn)
              ListTile(
                leading: const Icon(Icons.login),
                title: const Text('Se connecter ou créer un compte'),
                onTap: () {
                  Navigator.of(sheetContext).pop();
                  context.push('/auth');
                },
              ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  Future<void> _addToCart(Map<String, dynamic> product) async {
    if (product['is_demo'] == true) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Article fictif de démonstration : achat désactivé.'),
        ),
      );
      return;
    }
    final cart = ref.read(cartRepositoryProvider);
    final client = ref.read(supabaseProvider);

    if (client == null || cart == null || client.auth.currentUser == null) {
      if (mounted) context.push('/auth');
      return;
    }

    try {
      await cart.addToCart(productId: product['id'].toString());
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Produit ajouté au panier.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Impossible d’ajouter le produit : $error')),
      );
    }
  }

  /// « Tous les rayons » : la grille complète, seulement à la demande.
  Future<void> _showAllAisles() async {
    final index = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Tous les rayons',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              _TypeGrid(
                types: _metadata.types,
                onSelected: (i) => Navigator.pop(sheet, i),
              ),
            ],
          ),
        ),
      ),
    );
    if (index != null && mounted) _selectTab(_allTypeTabs[index]);
  }

  @override
  Widget build(BuildContext context) {
    final discountedProducts = _products.where((product) {
      if (product['is_demo'] == true) return false;
      final price = num.tryParse(product['price']?.toString() ?? '');
      final compareAt = num.tryParse(
        product['compare_at_price']?.toString() ?? '',
      );
      return price != null && compareAt != null && compareAt > price;
    }).take(6).toList(growable: false);

    final catalog = ref.read(catalogRepositoryProvider);

    return Scaffold(
      backgroundColor: _Palette.pageBg,
      body: SafeArea(
        bottom: false,
        child: FutureBuilder<_CatalogMetadata>(
          future: _metadataFuture,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting &&
                snapshot.data == null) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return AppErrorView(
                message: 'Impossible de charger le catalogue : '
                    '${snapshot.error}',
                onRetry: () =>
                    setState(() => _metadataFuture = _loadMetadata()),
              );
            }

            final categories = _tabCategories;

            return RefreshIndicator(
              color: _Palette.red,
              onRefresh: () => _loadProducts(reset: true),
              child: CustomScrollView(
                controller: _scrollController,
                slivers: [
                  SliverPersistentHeader(
                    pinned: true,
                    delegate: _SearchAndTabsHeader(
                      tabs: _tabs,
                      selected: _tab,
                      search: _search,
                      onTabSelected: _selectTab,
                      onSearch: _applySearch,
                    ),
                  ),
                  if (!_tab.isRestaurants)
                    SliverToBoxAdapter(
                      child: PriceFilterBar(
                        filter: _filter,
                        onChanged: _setFilter,
                      ),
                    ),
                  if (_tab.isRecommended && _search.isEmpty)
                    const SliverToBoxAdapter(child: HomeBannerCarousel()),
                  if (_tab.isRecommended && _search.isEmpty)
                    // Une seule rangée de raccourcis (comme Pinduoduo), le
                    // reste de l'écran est pour les produits.
                    SliverToBoxAdapter(
                      child: _ShortcutRow(onAllAisles: _showAllAisles, flags: _flags),
                    ),
                  if (_tab.isRecommended && _search.isEmpty)
                    const SliverToBoxAdapter(child: HomeDealsStrip()),
                  if (categories.isNotEmpty)
                    SliverToBoxAdapter(
                      child: _CategoryTileGrid(
                        categories: categories,
                        selectedId: _selectedCategoryId,
                        onSelected: (id) => _selectCategory(
                          id == _selectedCategoryId ? null : id,
                        ),
                      ),
                    ),
                  if (categories.isNotEmpty && _search.isEmpty)
                    const SliverToBoxAdapter(child: _RankingStrip()),
                  if (_tab.isRecommended && _search.isEmpty)
                    const SliverToBoxAdapter(child: FlashSaleStrip()),
                  if (_tab.isRecommended &&
                      _search.isEmpty &&
                      _flags.isOn('sponsored_ads'))
                    const SliverToBoxAdapter(child: SponsoredStrip()),
                  if (_search.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                _showingSimilar
                                    ? 'Aucun résultat pour « $_search ». Articles similaires :'
                                    : 'Résultats pour « $_search »',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                            TextButton(
                              onPressed: () => _applySearch(''),
                              child: const Text('Effacer'),
                            ),
                          ],
                        ),
                      ),
                    ),
                  if (_tab.isRestaurants && _search.isEmpty)
                    const SliverToBoxAdapter(child: RestaurantsFeed())
                  else ...[
                    if (_tab.isExpiry && _search.isEmpty)
                      const SliverToBoxAdapter(child: ExpiryIntro()),
                    ..._productSlivers(),
                  ],
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: const MainBottomBar(current: MainTab.home),
    );
  }

  List<Widget> _productSlivers() {
    if (_productsError != null && _products.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.wifi_off_outlined, size: 42),
                  const SizedBox(height: 8),
                  const Text('Le catalogue n’a pas pu être chargé.'),
                  const SizedBox(height: 12),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: _Palette.red,
                    ),
                    onPressed: () => _loadProducts(reset: true),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ];
    }

    if (_products.isEmpty && !_loadingProducts) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                _tab.isExpiry
                    ? 'Aucun produit proche de sa date de péremption.'
                    : 'Aucun produit disponible pour le moment.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ];
    }

    final catalog = ref.read(catalogRepositoryProvider);
    final feed = _tab.isRecommended && _search.isEmpty
        ? weaveSponsored(_products, _ads)
        : [for (final p in _products) (p, false)];

    return [
      SliverPadding(
        padding: const EdgeInsets.only(top: 8),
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
                // Image carrée + titre (2 lignes) + badges + prix.
                mainAxisExtent: width + 112,
              ),
              delegate: SliverChildBuilderDelegate(
                (context, index) {
                  if (index >= feed.length) {
                    return const Center(
                      child: CircularProgressIndicator(color: _Palette.red),
                    );
                  }
                  final product = feed[index].$1;
                  final sponsored = feed[index].$2;
                  final storagePath = _firstImagePath(product);
                  final tile = ProductTile(
                    product: product,
                    onOpen: () {
                      if (sponsored) {
                        unawaited(catalog?.recordAdEvents(
                            ['${product['id']}'], 'click'));
                      }
                      context.push('/product/${product['id']}');
                    },
                    imageUrl: storagePath == null || catalog == null
                        ? Future.value(null)
                        : catalog.productImageUrl(storagePath),
                    onAdd: () => _addToCart(product),
                  );
                  if (!sponsored) return tile;
                  return Stack(children: [
                    Positioned.fill(child: tile),
                    const Positioned(
                      top: 6,
                      left: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: Color(0xCC000000),
                          borderRadius: BorderRadius.all(Radius.circular(4)),
                        ),
                        child: Padding(
                          padding:
                              EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          child: Text('Sponsorisé',
                              style: TextStyle(
                                  color: Colors.white, fontSize: 10)),
                        ),
                      ),
                    ),
                  ]);
                },
                childCount: feed.length + (_loadingProducts ? 1 : 0),
              ),
            );
          },
        ),
      ),
    ];
  }

  static String? _firstImagePath(Map<String, dynamic> product) {
    final raw = product['product_images'];
    if (raw is! List || raw.isEmpty) return null;
    final images = raw.whereType<Map>().toList()
      ..sort((a, b) => ((a['sort_order'] as num?) ?? 0)
          .compareTo((b['sort_order'] as num?) ?? 0));
    return images.isEmpty ? null : images.first['storage_path']?.toString();
  }
}

class _CatalogMetadata {
  const _CatalogMetadata({required this.types, required this.categories});

  final List<Map<String, dynamic>> types;
  final List<Map<String, dynamic>> categories;
}

// ---------------------------------------------------------------------------
// En-tête fixe : barre de recherche + onglets texte défilants
// ---------------------------------------------------------------------------
class _SearchAndTabsHeader extends SliverPersistentHeaderDelegate {
  _SearchAndTabsHeader({
    required this.tabs,
    required this.selected,
    required this.search,
    required this.onTabSelected,
    required this.onSearch,
  });

  final List<_HomeTab> tabs;
  final _HomeTab selected;
  final String search;
  final ValueChanged<_HomeTab> onTabSelected;
  final ValueChanged<String> onSearch;

  static const _height = 92.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  bool _isSelected(_HomeTab tab) =>
      tab.route == null &&
      tab.id == selected.id &&
      tab.kind == selected.kind;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return Material(
      color: Colors.white,
      elevation: overlaps ? 1 : 0,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
            child: _SearchField(initial: search, onSubmitted: onSearch),
          ),
          SizedBox(
            height: 36,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 4),
              itemCount: tabs.length,
              itemBuilder: (context, index) {
                final tab = tabs[index];
                final active = _isSelected(tab);
                final color = tab.highlighted
                    ? _Palette.green
                    : active
                        ? _Palette.red
                        : const Color(0xFF222222);

                return InkWell(
                  onTap: () => onTabSelected(tab),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (tab.icon != null) ...[
                              Icon(tab.icon, size: 14, color: color),
                              const SizedBox(width: 2),
                            ],
                            Text(
                              tab.label,
                              style: TextStyle(
                                fontSize: 14,
                                color: color,
                                fontWeight: active || tab.highlighted
                                    ? FontWeight.w800
                                    : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: 2,
                          width: active ? 28 : 0,
                          decoration: BoxDecoration(
                            color: _Palette.red,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1, thickness: 0.5),
        ],
      ),
    );
  }

  IconData _iconForCategory(String? slug) {
    switch (slug) {
      case 'nouveautes':
        return Icons.new_releases_outlined;
      case 'bonnes-affaires':
      case 'promotions':
        return Icons.local_offer_outlined;
      case 'ventes-flash':
        return Icons.bolt_outlined;
      case 'achats-groupes':
        return Icons.groups_2_outlined;
      case 'vetements':
        return Icons.checkroom_outlined;
      case 'chaussures':
      case 'sacs-accessoires':
        return Icons.shopping_bag_outlined;
      case 'bijoux-montres':
        return Icons.diamond_outlined;
      case 'telephones':
        return Icons.phone_android_outlined;
      case 'informatique':
        return Icons.computer_outlined;
      case 'television-audio':
        return Icons.headphones_outlined;
      case 'accessoires-electroniques':
        return Icons.devices_other_outlined;
      case 'meubles':
        return Icons.chair_outlined;
      case 'cuisine':
        return Icons.kitchen_outlined;
      case 'decoration':
        return Icons.palette_outlined;
      case 'electromenager':
        return Icons.blender_outlined;
      case 'epicerie':
        return Icons.shopping_basket_outlined;
      case 'fruits-legumes':
        return Icons.eco_outlined;
      case 'boissons':
        return Icons.local_cafe_outlined;
      case 'produits-frais':
        return Icons.set_meal_outlined;
      case 'cosmetiques':
      case 'soins-corps':
        return Icons.spa_outlined;
      case 'parfums':
        return Icons.air_outlined;
      case 'coiffure':
        return Icons.content_cut_outlined;
      case 'cereales':
        return Icons.grain_outlined;
      case 'semences':
        return Icons.grass_outlined;
      case 'elevage':
        return Icons.pets_outlined;
      case 'materiel-agricole':
        return Icons.agriculture_outlined;
      case 'pieces-auto':
      case 'pieces-moto':
        return Icons.settings_outlined;
      case 'pneus':
        return Icons.tire_repair_outlined;
      case 'accessoires-auto-moto':
        return Icons.two_wheeler_outlined;
      case 'fitness':
      case 'sports':
        return Icons.fitness_center_outlined;
      case 'jouets':
        return Icons.toys_outlined;
      case 'loisirs':
        return Icons.sports_esports_outlined;
      case 'livres':
        return Icons.menu_book_outlined;
      case 'fournitures-scolaires':
      case 'papeterie':
        return Icons.edit_note_outlined;
      case 'materiel-bureau':
        return Icons.business_center_outlined;
      default:
        return Icons.category_outlined;
    }
  }

  @override
  bool shouldRebuild(covariant _SearchAndTabsHeader old) =>
      old.tabs.length != tabs.length ||
      old.selected != selected ||
      old.search != search;
}

class _SearchField extends StatefulWidget {
  const _SearchField({required this.initial, required this.onSubmitted});

  final String initial;
  final ValueChanged<String> onSubmitted;

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  late final _controller = TextEditingController(text: widget.initial);

  @override
  void didUpdateWidget(covariant _SearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initial != _controller.text && widget.initial.isEmpty) {
      _controller.clear();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _openSearch() async {
    final query = await context.push<String>(
      '/recherche',
      extra: _controller.text,
    );
    if (query == null || !mounted) return;
    _controller.text = query;
    widget.onSubmitted(query);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: TextField(
        controller: _controller,
        // Ouvre la page de recherche (récentes, populaires, photo).
        readOnly: true,
        onTap: _openSearch,
        maxLength: 80,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          counterText: '',
          isDense: true,
          filled: true,
          fillColor: _Palette.searchBg,
          hintText: 'Riz 25 kg en gros, pagne, téléphone…',
          hintStyle: const TextStyle(color: _Palette.textMuted, fontSize: 14),
          prefixIcon: const Icon(Icons.search, color: _Palette.textMuted),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Consumer(
                builder: (context, ref, _) => imageSearchHidden(ref)
                    ? const SizedBox.shrink()
                    : IconButton(
                  tooltip: 'Chercher avec une photo',
                  visualDensity: VisualDensity.compact,
                  onPressed: () async {
                    final query = await searchByImage(
                      context,
                      ref.read(supabaseProvider),
                    );
                    if (query == null || !mounted) return;
                    _controller.text = query;
                    widget.onSubmitted(query);
                  },
                  icon: const Icon(
                    Icons.photo_camera_outlined,
                    color: _Palette.textMuted,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Rechercher',
                visualDensity: VisualDensity.compact,
                onPressed: _openSearch,
                icon: const Icon(
                  Icons.arrow_forward,
                  color: _Palette.textMuted,
                ),
              ),
            ],
          ),
          contentPadding: EdgeInsets.zero,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: _Palette.red, width: 1),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Grille des catégories
// ---------------------------------------------------------------------------
/// Nombre de colonnes de la grille de catégories d'un onglet.
const categoryGridColumns = 5;

/// Nombre de lignes occupées par `count` catégories dans la grille.
int categoryGridRows(int count, {int columns = categoryGridColumns}) =>
    count <= 0 ? 0 : (count + columns - 1) ~/ columns;

/// Grille de catégories d'un onglet, sur plusieurs lignes comme Pinduoduo :
/// chaque case = photo (ou pictogramme) + nom. Un second appui désélectionne.
class _CategoryTileGrid extends StatelessWidget {
  const _CategoryTileGrid({
    required this.categories,
    required this.selectedId,
    required this.onSelected,
  });

  final List<Map<String, dynamic>> categories;
  final String? selectedId;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(6, 10, 6, 6),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: categories.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: categoryGridColumns,
          mainAxisExtent: 88,
        ),
        itemBuilder: (context, index) {
          final category = categories[index];
          final id = category['id']?.toString();
          final selected = id != null && id == selectedId;
          final image = (category['image_url'] ?? category['icon_url'])?.toString();
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onSelected(id),
            child: Column(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: selected
                      ? BoxDecoration(
                          border: Border.all(color: _Palette.red, width: 2),
                          borderRadius: BorderRadius.circular(8),
                        )
                      : null,
                  child: _CategoryPicture(
                    url: image,
                    emoji: categoryEmoji(category['name']?.toString() ?? ''),
                    emojiSize: 26,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  category['name']?.toString() ?? '',
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    height: 1.15,
                    color: selected ? _Palette.red : const Color(0xFF555555),
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Deux cartes sous la grille : « Classement » et « Bons plans »
/// (comme 排行榜 et 品质优选 sur Pinduoduo).
class _RankingStrip extends StatelessWidget {
  const _RankingStrip();

  @override
  Widget build(BuildContext context) {
    Widget card(String emoji, String title, String subtitle, String route) {
      return Expanded(
        child: InkWell(
          onTap: () => context.push(route),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Text(emoji, style: const TextStyle(fontSize: 22)),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontWeight: FontWeight.w800, fontSize: 14)),
                      Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 11, color: Color(0xFF999999))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      child: Row(
        children: [
          card('🏆', 'Classement', 'Mis à jour chaque jour', '/top-ventes'),
          Container(width: 1, height: 36, color: const Color(0xFFEEEEEE)),
          card('🔥', 'Bons plans', 'Promotions du moment', '/promotions'),
        ],
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Raccourcis ronds de l'onglet Recommandés (vers des fonctions réelles)
// ---------------------------------------------------------------------------
/// Une rangée de 5 raccourcis ronds, comme « 限时秒杀 · 9块9特卖 · … » sur
/// Pinduoduo. Les rayons complets s'ouvrent seulement à la demande.
class _ShortcutRow extends StatelessWidget {
  const _ShortcutRow({required this.onAllAisles, required this.flags});

  final VoidCallback onAllAisles;
  final FeatureFlags flags;

  @override
  Widget build(BuildContext context) {
    Widget item(String emoji, String label, Color bg, VoidCallback onTap) => Expanded(
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(10),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
                    child: Text(emoji, style: const TextStyle(fontSize: 18)),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11.5, color: Color(0xFF333333)),
                  ),
                ],
              ),
            ),
          ),
        );

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      child: Row(
        children: [
          if (flags.isOn('flash_sales'))
            item('⚡', 'Vente flash', const Color(0xFFFFE8E6), () => context.push('/promotions')),
          if (flags.isOn('group_buy'))
            item('👥', 'Achat groupé', const Color(0xFFE6F4EA), () => context.push('/group-buy')),
          item('💳', 'Recharge', const Color(0xFFE6F1FB), () => context.push('/portefeuille')),
          item('🏆', 'Top ventes', const Color(0xFFFFF4D6), () => context.push('/top-ventes')),
          item('▦', 'Autres', const Color(0xFFEAF1FF), onAllAisles),
        ],
      ),
    );
  }
}

/// Onglet « Recommandés » : les rayons en grille d'images (5 par ligne).
class _TypeGrid extends StatelessWidget {
  const _TypeGrid({required this.types, required this.onSelected});

  final List<Map<String, dynamic>> types;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final visible = types.take(15).toList();
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 4),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: visible.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisExtent: 96,
        ),
        itemBuilder: (context, index) {
          final type = visible[index];
          final slug = type['slug']?.toString();
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onSelected(index),
            child: Column(
              children: [
                SizedBox(
                  width: 62,
                  height: 62,
                  child: _CategoryPicture(
                    url: type['image_url']?.toString(),
                    emoji: typeEmoji(slug),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  shortTypeLabel(slug, type['name']?.toString() ?? ''),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    color: Color(0xFF444444),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}



/// Photo d'un rayon ou d'une catégorie, comme sur Pinduoduo : photo sur fond
/// blanc, sans cadre. Tant qu'aucune photo n'est ajoutée (Administration →
/// Photos des catégories), un pictogramme en couleur la remplace.
class _CategoryPicture extends StatelessWidget {
  const _CategoryPicture({required this.url, required this.emoji, this.emojiSize = 32});

  final String? url;
  final String emoji;
  final double emojiSize;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFF6F6F6),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(emoji, style: TextStyle(fontSize: emojiSize)),
    );
    final link = url;
    if (link == null || !link.startsWith('http')) return fallback;
    return Image.network(
      link,
      fit: BoxFit.contain,
      errorBuilder: (_, _, _) => fallback,
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : const SizedBox.shrink(),
    );
  }
}
