import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../../modules/presentation/service_module_sliver.dart';

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  final _scrollController = ScrollController();
  final _searchController = TextEditingController();

  late Future<_CatalogMetadata> _metadataFuture;
  List<Map<String, dynamic>> _products = [];
  String? _selectedTypeId;
  String? _selectedCategoryId;
  int _page = 0;
  bool _loadingProducts = false;
  bool _hasMore = true;
  int _productRequestId = 0;
  String? _productsError;
  String _searchQuery = '';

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

    final types = results[0];
    final categories = results[1];

    if (!mounted) {
      return _CatalogMetadata(types: types, categories: categories);
    }

    if (types.isNotEmpty && _selectedTypeId == null) {
      _selectedTypeId = types.first['id']?.toString();
    }

    await _loadProducts(reset: true);

    return _CatalogMetadata(
      types: types,
      categories: categories,
    );
  }

  Future<void> _loadProducts({required bool reset}) async {
    if ((!reset && _loadingProducts) || (!reset && !_hasMore)) return;

    final repo = ref.read(catalogRepositoryProvider);
    if (repo == null) return;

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
        searchQuery: _searchQuery,
        offset: _page * 24,
        limit: 24,
      );

      if (!mounted || requestId != _productRequestId) return;

      setState(() {
        if (reset) {
          _products = rows;
        } else {
          _products = [..._products, ...rows];
        }

        _hasMore = rows.length == 24;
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

  void _onScroll() {
    if (!_scrollController.hasClients) return;

    if (_scrollController.position.extentAfter < 700) {
      _loadProducts(reset: false);
    }
  }

  void _selectCategory(String? categoryId) {
    setState(() => _selectedCategoryId = categoryId);
    _loadProducts(reset: true);
  }

  List<Map<String, dynamic>> _visibleCategories(
    _CatalogMetadata metadata,
  ) {
    if (_selectedTypeId == null) return metadata.categories;

    return metadata.categories
        .where(
          (item) => item['category_type_id']?.toString() == _selectedTypeId,
        )
        .toList();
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
        SnackBar(
          content: Text(
            'Impossible d’ajouter le produit : ' + error.toString(),
          ),
        ),
      );
    }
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
      appBar: AppBar(
        titleSpacing: 12,
        title: SizedBox(
          height: 42,
          child: TextField(
            controller: _searchController,
            textInputAction: TextInputAction.search,
            onSubmitted: (value) {
              setState(() => _searchQuery = value.trim());
              _loadProducts(reset: true);
            },
            decoration: InputDecoration(
              hintText: 'Rechercher un produit...',
              prefixIcon: const Icon(Icons.search, size: 20),
              suffixIcon: _searchQuery.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Effacer la recherche',
                      onPressed: () {
                        _searchController.clear();
                        setState(() => _searchQuery = '');
                        _loadProducts(reset: true);
                      },
                      icon: const Icon(Icons.close, size: 18),
                    ),
              filled: true,
              fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
              contentPadding: const EdgeInsets.symmetric(vertical: 8),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide.none,
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(24),
                borderSide: BorderSide(
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Panier',
            onPressed: () => context.push('/cart'),
            icon: const Icon(Icons.shopping_cart_outlined),
          ),
          const AccountSessionActionButton(),
        ],
      ),
      body: FutureBuilder<_CatalogMetadata>(
        future: _metadataFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              snapshot.data == null) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return AppErrorView(
              message: 'Impossible de charger le catalogue : ' +
                  snapshot.error.toString(),
              onRetry: () {
                setState(() => _metadataFuture = _loadMetadata());
              },
            );
          }

          final metadata = snapshot.data ??
              const _CatalogMetadata(types: [], categories: []);

          final categories = _visibleCategories(metadata);

          return CustomScrollView(
            controller: _scrollController,
            slivers: [
              SliverPersistentHeader(
                pinned: true,
                delegate: _CatalogHeaderDelegate(
                  types: metadata.types,
                  categories: categories,
                  selectedTypeId: _selectedTypeId,
                  selectedCategoryId: _selectedCategoryId,
                  onTypeSelected: (id) {
                    setState(() {
                      _selectedTypeId = id;
                      _selectedCategoryId = null;
                    });
                    _loadProducts(reset: true);
                  },
                  onCategorySelected: _selectCategory,
                ),
              ),
              SliverToBoxAdapter(
                child: _MarketplacePromoBanner(
                  onTap: () => context.push('/promotions'),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 88,
                  child: ListView.separated(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    scrollDirection: Axis.horizontal,
                    itemCount: 4,
                    separatorBuilder: (_, __) => const SizedBox(width: 10),
                    itemBuilder: (context, index) {
                      final actions = [
                        _HomeQuickAction(
                          icon: Icons.local_offer_outlined,
                          label: 'Promotions',
                          onTap: () => context.push('/promotions'),
                        ),
                        _HomeQuickAction(
                          icon: Icons.restaurant_outlined,
                          label: 'Restaurants',
                          onTap: () => context.push('/restaurants'),
                        ),
                        _HomeQuickAction(
                          icon: Icons.directions_bus_outlined,
                          label: 'Transport',
                          onTap: () => context.push('/transport'),
                        ),
                        _HomeQuickAction(
                          icon: Icons.inventory_2_outlined,
                          label: 'Colis',
                          onTap: () => context.push('/parcels'),
                        ),
                      ];
                      return actions[index];
                    },
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: _MarketplaceDiscoveryRail(
                  onGroupBuy: () => context.push('/group-buy'),
                  onPromotions: () => context.push('/promotions'),
                  onServices: () => context.push('/services'),
                ),
              ),
              if (discountedProducts.isNotEmpty && catalog != null)
                SliverToBoxAdapter(
                  child: _PriceDropRail(
                    products: discountedProducts,
                    resolveImage: catalog.productImageUrl,
                    onOpen: (product) => context.push(
                      '/products/' + product['id'].toString(),
                    ),
                    onSeeAll: () => context.push('/promotions'),
                  ),
                ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 18, 14, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _searchQuery.isEmpty
                                  ? 'Sélection du Burkina'
                                  : 'Résultats de recherche',
                              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Des boutiques locales, des prix en FCFA',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      Text(
                        '${_products.length} articles',
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                    ],
                  ),
                ),
              ),
              if (_productsError != null && _products.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 18),
                    child: Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(18),
                        border: Border.all(
                          color: Theme.of(context).colorScheme.outlineVariant,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.cloud_off_outlined,
                            size: 38,
                            color: Theme.of(context).colorScheme.error,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'Le catalogue est momentanément indisponible.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Les autres services restent accessibles. Réessayez le chargement des produits.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                          const SizedBox(height: 14),
                          FilledButton.icon(
                            onPressed: () => _loadProducts(reset: true),
                            icon: const Icon(Icons.refresh),
                            label: const Text('Réessayer'),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (_products.isEmpty && !_loadingProducts)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 22),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(22),
                      decoration: BoxDecoration(
                        color: Theme.of(context).colorScheme.surface,
                        borderRadius: BorderRadius.circular(18),
                      ),
                      child: Column(
                        children: [
                          const Icon(Icons.storefront_outlined, size: 38),
                          const SizedBox(height: 10),
                          const Text(
                            'Les prochaines bonnes affaires arrivent ici.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            'Découvrez dès maintenant les restaurants, les transports et les services disponibles.',
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverPadding(
                  padding: const EdgeInsets.all(12),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        if (index >= _products.length) {
                          return const Center(
                            child: Padding(
                              padding: EdgeInsets.all(16),
                              child: CircularProgressIndicator(),
                            ),
                          );
                        }

                        final product = _products[index];
                        final rawImages = product['product_images'];
                        final firstImage = rawImages is List &&
                                rawImages.isNotEmpty &&
                                rawImages.first is Map
                            ? Map<String, dynamic>.from(rawImages.first as Map)
                            : const <String, dynamic>{};
                        final storagePath =
                            firstImage['storage_path']?.toString();
                        final catalog = ref.read(catalogRepositoryProvider);

                        return _ProductCard(
                          product: product,
                          imageUrl: storagePath == null || catalog == null
                              ? Future.value(null)
                              : catalog.productImageUrl(storagePath),
                          onAdd: () => _addToCart(product),
                          onOpen: () {
                            if (product['is_demo'] == true) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('Fiche fictive : cet article sert uniquement à présenter la catégorie.'),
                                ),
                              );
                              return;
                            }
                            context.push('/products/' + product['id'].toString());
                          },
                        );
                      },
                      childCount:
                          _products.length + (_loadingProducts ? 1 : 0),
                    ),
                    gridDelegate:
                        const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 220,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      mainAxisExtent: 278,
                    ),
                  ),
                ),
              const ServiceModuleSliver(),
            ],
          );
        },
      ),
      bottomNavigationBar: NavigationBar(
        height: 68,
        selectedIndex: 0,
        labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
        onDestinationSelected: (index) {
          switch (index) {
            case 0:
              context.go('/');
              break;
            case 1:
              context.push('/orders');
              break;
            case 2:
              context.push('/promotions');
              break;
            case 3:
              context.push('/messages');
              break;
            case 4:
              _openAccountMenu();
              break;
          }
        },
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.home_outlined),
            selectedIcon: Icon(Icons.home_rounded),
            label: 'Accueil',
          ),
          NavigationDestination(
            icon: Icon(Icons.receipt_long_outlined),
            selectedIcon: Icon(Icons.receipt_long),
            label: 'Suivi',
          ),
          NavigationDestination(
            icon: Icon(Icons.local_offer_outlined),
            selectedIcon: Icon(Icons.local_offer),
            label: 'Promos',
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat_bubble),
            label: 'Messages',
          ),
          NavigationDestination(
            icon: Icon(Icons.person_outline),
            selectedIcon: Icon(Icons.person),
            label: 'Compte',
          ),
        ],
      ),
    );
  }
}

class _MarketplacePromoBanner extends StatelessWidget {
  const _MarketplacePromoBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
      child: Material(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(18),
          child: SizedBox(
            height: 112,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          'Les bonnes affaires du Burkina',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: colors.onPrimaryContainer,
                              ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Découvrez les offres des boutiques locales',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                color: colors.onPrimaryContainer,
                              ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          'Voir les promotions  ›',
                          style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                color: colors.onPrimaryContainer,
                                fontWeight: FontWeight.w700,
                              ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Icon(
                    Icons.local_mall_outlined,
                    size: 48,
                    color: colors.onPrimaryContainer,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeQuickAction extends StatelessWidget {
  const _HomeQuickAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 82,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircleAvatar(
              radius: 25,
              backgroundColor: Theme.of(context).colorScheme.secondaryContainer,
              child: Icon(
                icon,
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _PriceDropRail extends StatelessWidget {
  const _PriceDropRail({
    required this.products,
    required this.resolveImage,
    required this.onOpen,
    required this.onSeeAll,
  });

  final List<Map<String, dynamic>> products;
  final Future<String?> Function(String storagePath) resolveImage;
  final ValueChanged<Map<String, dynamic>> onOpen;
  final VoidCallback onSeeAll;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 16, 14, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Prix réduits',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      'Les promotions réellement publiées par les boutiques',
                      style: textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: onSeeAll,
                child: const Text('Tout voir'),
              ),
            ],
          ),
        ),
        SizedBox(
          height: 190,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            scrollDirection: Axis.horizontal,
            itemCount: products.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final product = products[index];
              final price = num.tryParse(
                    product['price']?.toString() ?? '',
                  ) ??
                  0;
              final compareAt = num.tryParse(
                product['compare_at_price']?.toString() ?? '',
              )!;
              final discount = compareAt > 0
                  ? ((compareAt - price) / compareAt * 100).round()
                  : 0;
              final rawImages = product['product_images'];
              final firstImage = rawImages is List &&
                      rawImages.isNotEmpty &&
                      rawImages.first is Map
                  ? Map<String, dynamic>.from(rawImages.first as Map)
                  : const <String, dynamic>{};
              final path = firstImage['storage_path']?.toString();

              return SizedBox(
                width: 136,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  elevation: 1,
                  child: InkWell(
                    onTap: () => onOpen(product),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Expanded(
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (path == null || path.isEmpty)
                                const _ProductImagePlaceholder()
                              else
                                FutureBuilder<String?>(
                                  future: resolveImage(path),
                                  builder: (context, snapshot) {
                                    final url = snapshot.data;
                                    if (url == null || url.isEmpty) {
                                      return const _ProductImagePlaceholder();
                                    }
                                    return Image.network(
                                      url,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) =>
                                          const _ProductImagePlaceholder(),
                                    );
                                  },
                                ),
                              Positioned(
                                top: 6,
                                left: 6,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.error,
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 3,
                                    ),
                                    child: Text(
                                      '-$discount%',
                                      style: TextStyle(
                                        color: Theme.of(context).colorScheme.onError,
                                        fontWeight: FontWeight.w800,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 5, 8, 1),
                          child: Text(
                            product['name']?.toString() ?? 'Produit',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelMedium,
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(8, 0, 8, 7),
                          child: Text(
                            '${price.toStringAsFixed(0)} XOF',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: textTheme.labelLarge?.copyWith(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _MarketplaceDiscoveryRail extends StatelessWidget {
  const _MarketplaceDiscoveryRail({
    required this.onGroupBuy,
    required this.onPromotions,
    required this.onServices,
  });

  final VoidCallback onGroupBuy;
  final VoidCallback onPromotions;
  final VoidCallback onServices;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final items = [
      (
        icon: Icons.groups_2_outlined,
        title: 'Achats groupés',
        subtitle: 'Économisez à plusieurs',
        color: colorScheme.tertiaryContainer,
        onTap: onGroupBuy,
      ),
      (
        icon: Icons.storefront_outlined,
        title: 'Offres des boutiques',
        subtitle: 'Bons plans locaux',
        color: colorScheme.primaryContainer,
        onTap: onPromotions,
      ),
      (
        icon: Icons.handyman_outlined,
        title: 'Services rapides',
        subtitle: 'Des pros près de vous',
        color: colorScheme.secondaryContainer,
        onTap: onServices,
      ),
    ];

    return SizedBox(
      height: 88,
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        separatorBuilder: (_, __) => const SizedBox(width: 10),
        itemBuilder: (context, index) {
          final item = items[index];
          return SizedBox(
            width: 205,
            child: Material(
              color: item.color,
              borderRadius: BorderRadius.circular(15),
              child: InkWell(
                onTap: item.onTap,
                borderRadius: BorderRadius.circular(15),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  child: Row(
                    children: [
                      Icon(item.icon, size: 28),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right, size: 18),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CatalogMetadata {
  const _CatalogMetadata({
    required this.types,
    required this.categories,
  });

  final List<Map<String, dynamic>> types;
  final List<Map<String, dynamic>> categories;
}

class _CatalogHeaderDelegate extends SliverPersistentHeaderDelegate {
  _CatalogHeaderDelegate({
    required this.types,
    required this.categories,
    required this.selectedTypeId,
    required this.selectedCategoryId,
    required this.onTypeSelected,
    required this.onCategorySelected,
  });

  final List<Map<String, dynamic>> types;
  final List<Map<String, dynamic>> categories;
  final String? selectedTypeId;
  final String? selectedCategoryId;
  final ValueChanged<String?> onTypeSelected;
  final ValueChanged<String?> onCategorySelected;

  @override
  double get minExtent =>
      types.isEmpty && categories.isEmpty ? 0 : 152;

  @override
  double get maxExtent =>
      types.isEmpty && categories.isEmpty ? 0 : 152;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return Material(
      elevation: overlapsContent ? 2 : 0,
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
        child: Column(
          children: [
            SizedBox(
              height: 42,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: types.length,
                separatorBuilder: (_, __) => const SizedBox(width: 8),
                itemBuilder: (_, index) {
                  final type = types[index];
                  final id = type['id']?.toString();

                  final selected = id == selectedTypeId;
                  final primary = Theme.of(context).colorScheme.primary;

                  return InkWell(
                    onTap: () => onTypeSelected(id),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          Expanded(
                            child: Center(
                              child: Text(
                                type['name']?.toString() ?? '',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                                      color: selected
                                          ? primary
                                          : Theme.of(context).colorScheme.onSurface,
                                      fontWeight: selected
                                          ? FontWeight.w900
                                          : FontWeight.w600,
                                    ),
                              ),
                            ),
                          ),
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            height: 3,
                            width: selected ? 34 : 12,
                            decoration: BoxDecoration(
                              color: selected ? primary : Colors.transparent,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            SizedBox(
              height: 92,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: categories.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (_, index) {
                  final category = categories[index];
                  final id = category['id']?.toString();
                  final selected = id == selectedCategoryId;

                  return InkWell(
                    borderRadius: BorderRadius.circular(42),
                    onTap: () => onCategorySelected(
                      selected ? null : id,
                    ),
                    child: SizedBox(
                      width: 72,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            width: 58,
                            height: 58,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: selected
                                  ? Theme.of(context).colorScheme.primaryContainer
                                  : Theme.of(context).colorScheme.surfaceContainerHighest,
                              border: Border.all(
                                color: selected
                                    ? Theme.of(context).colorScheme.primary
                                    : Theme.of(context).colorScheme.outlineVariant,
                                width: selected ? 2 : 0.7,
                              ),
                            ),
                            child: Icon(
                              _iconForCategory(category['slug']?.toString()),
                              color: selected
                                  ? Theme.of(context).colorScheme.primary
                                  : Theme.of(context).colorScheme.onSurfaceVariant,
                              size: 25,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            category['name']?.toString() ?? '',
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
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
  bool shouldRebuild(covariant _CatalogHeaderDelegate oldDelegate) {
    return oldDelegate.types != types ||
        oldDelegate.categories != categories ||
        oldDelegate.selectedTypeId != selectedTypeId ||
        oldDelegate.selectedCategoryId != selectedCategoryId;
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard({
    required this.product,
    required this.imageUrl,
    required this.onAdd,
    required this.onOpen,
  });

  final Map<String, dynamic> product;
  final Future<String?> imageUrl;
  final VoidCallback onAdd;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final rawShop = product['shops'];
    final shop = rawShop is Map
        ? Map<String, dynamic>.from(rawShop)
        : const <String, dynamic>{};
    final price = num.tryParse(product['price']?.toString() ?? '') ?? 0;
    final compareAt = num.tryParse(
      product['compare_at_price']?.toString() ?? '',
    );
    final hasDiscount = compareAt != null && compareAt > price && compareAt > 0;
    final discountPercent =
        hasDiscount ? ((compareAt - price) / compareAt * 100).round() : 0;

    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      elevation: 1,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            flex: 6,
            child: InkWell(
              onTap: onOpen,
              child: FutureBuilder<String?>(
                future: imageUrl,
              builder: (context, snapshot) {
                final url = snapshot.data;
                if (url == null || url.isEmpty) {
                  return Stack(
                    fit: StackFit.expand,
                    children: [
                      const _ProductImagePlaceholder(),
                      if (product['is_demo'] == true)
                        const Positioned(
                          top: 8,
                          left: 8,
                          child: _DemoProductBadge(),
                        ),
                    ],
                  );
                }
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    Image.network(
                      url,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const _ProductImagePlaceholder(),
                    ),
                    if (product['is_demo'] == true)
                      const Positioned(
                        top: 8,
                        left: 8,
                        child: _DemoProductBadge(),
                      ),
                    if (hasDiscount)
                      Positioned(
                        top: 8,
                        left: 8,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.error,
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            child: Text(
                              '-$discountPercent%',
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.onError,
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                );
              },
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 3),
            child: InkWell(
              onTap: onOpen,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (product['is_demo'] == true)
                    Text(
                      'ARTICLE FICTIF',
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                            color: Theme.of(context).colorScheme.tertiary,
                            fontWeight: FontWeight.w800,
                          ),
                    ),
                  Text(
                    product['name']?.toString() ?? 'Produit',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w600, height: 1.2),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    '${price.toStringAsFixed(0)} XOF',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                if (hasDiscount) ...[
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      '${compareAt.toStringAsFixed(0)}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            decoration: TextDecoration.lineThrough,
                          ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 6, 6),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    shop['name']?.toString() ?? 'Boutique',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Ajouter au panier',
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_shopping_cart_outlined, size: 20),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DemoProductBadge extends StatelessWidget {
  const _DemoProductBadge();

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.tertiaryContainer,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Text(
          'DÉMO',
          style: TextStyle(
            color: Theme.of(context).colorScheme.onTertiaryContainer,
            fontWeight: FontWeight.w900,
            fontSize: 11,
          ),
        ),
      ),
    );
  }
}

class _ProductImagePlaceholder extends StatelessWidget {
  const _ProductImagePlaceholder();

  @override
  Widget build(BuildContext context) {
    return const Center(
      child: Icon(Icons.image_outlined, size: 54),
    );
  }
}
