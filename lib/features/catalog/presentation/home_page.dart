import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../../../core/widgets/app_error_view.dart';
import '../../modules/presentation/service_module_sliver.dart';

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
        label = 'Recommandés',
        route = null,
        highlighted = false,
        icon = null;

  const _HomeTab.shortcut(this.label, this.route, this.icon)
      : id = null,
        highlighted = true;

  const _HomeTab.type(this.id, this.label)
      : route = null,
        highlighted = false,
        icon = null;

  final String? id;
  final String label;
  final String? route;
  final bool highlighted;
  final IconData? icon;

  bool get isRecommended => id == null && route == null;
}

class HomePage extends ConsumerStatefulWidget {
  const HomePage({super.key});

  @override
  ConsumerState<HomePage> createState() => _HomePageState();
}

class _HomePageState extends ConsumerState<HomePage> {
  static const _pageSize = 24;

  final _scrollController = ScrollController();

  late Future<_CatalogMetadata> _metadataFuture;
  List<Map<String, dynamic>> _products = [];
  _HomeTab _tab = const _HomeTab.recommended();
  String? _selectedCategoryId;
  String _search = '';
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
    await _loadProducts(reset: true);
    return _metadata;
  }

  List<_HomeTab> get _tabs => [
        const _HomeTab.recommended(),
        const _HomeTab.shortcut('Achat groupé', '/group-buy', Icons.groups_2),
        const _HomeTab.shortcut('Anti-gaspi', '/expiry', Icons.eco),
        for (final type in _metadata.types)
          _HomeTab.type(
            type['id']?.toString(),
            type['name']?.toString() ?? '',
          ),
      ];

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
        offset: _page * _pageSize,
        limit: _pageSize,
      );

      if (!mounted || requestId != _productRequestId) return;

      setState(() {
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
    _loadProducts(reset: true);
  }

  Future<void> _addToCart(Map<String, dynamic> product) async {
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

  void _openAccountSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (sheetContext) {
        void go(String route) {
          Navigator.of(sheetContext).pop();
          context.push(route);
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.receipt_long_outlined),
                title: const Text('Mes commandes'),
                onTap: () => go('/orders'),
              ),
              ListTile(
                leading: const Icon(Icons.shopping_cart_outlined),
                title: const Text('Mon panier'),
                onTap: () => go('/cart'),
              ),
              ListTile(
                leading: const Icon(Icons.groups_2_outlined),
                title: const Text('Mes achats groupés'),
                onTap: () => go('/group-buy'),
              ),
              ListTile(
                leading: const Icon(Icons.notifications_none),
                title: const Text('Notifications'),
                onTap: () => go('/notifications'),
              ),
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: const Text('Espace vendeur'),
                onTap: () => go('/seller'),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: AccountSessionActionButton(),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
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
                  if (_tab.isRecommended && _search.isEmpty) ...[
                    SliverToBoxAdapter(
                      child: _GroupBuyBanner(
                        onTap: () => context.push('/group-buy'),
                      ),
                    ),
                    const ServiceModuleSliver(),
                  ],
                  if (categories.isNotEmpty)
                    SliverToBoxAdapter(
                      child: _CategoryIconGrid(
                        categories: categories,
                        selectedId: _selectedCategoryId,
                        onSelected: (id) => _selectCategory(
                          id == _selectedCategoryId ? null : id,
                        ),
                      ),
                    ),
                  if (_search.isNotEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                'Résultats pour « $_search »',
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
                  ..._productSlivers(),
                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                ],
              ),
            );
          },
        ),
      ),
      bottomNavigationBar: _HomeBottomBar(
        onFollows: () => context.push('/follows'),
        onDeals: () => context.push('/promotions'),
        onMessages: () => context.push('/messages'),
        onAccount: _openAccountSheet,
      ),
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
      return const [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Padding(
              padding: EdgeInsets.all(24),
              child: Text(
                'Aucun produit disponible pour le moment.',
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ),
      ];
    }

    final catalog = ref.read(catalogRepositoryProvider);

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
                  if (index >= _products.length) {
                    return const Center(
                      child: CircularProgressIndicator(color: _Palette.red),
                    );
                  }
                  final product = _products[index];
                  final storagePath = _firstImagePath(product);
                  return _ProductTile(
                    product: product,
                    imageUrl: storagePath == null || catalog == null
                        ? Future.value(null)
                        : catalog.productImageUrl(storagePath),
                    onAdd: () => _addToCart(product),
                  );
                },
                childCount: _products.length + (_loadingProducts ? 1 : 0),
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

  static const _height = 108.0;

  @override
  double get minExtent => _height;

  @override
  double get maxExtent => _height;

  bool _isSelected(_HomeTab tab) =>
      tab.route == null &&
      tab.id == selected.id &&
      tab.isRecommended == selected.isRecommended;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlaps) {
    return Material(
      color: Colors.white,
      elevation: overlaps ? 1 : 0,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
            child: _SearchField(initial: search, onSubmitted: onSearch),
          ),
          SizedBox(
            height: 48,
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
                              Icon(tab.icon, size: 17, color: color),
                              const SizedBox(width: 2),
                            ],
                            Text(
                              tab.label,
                              style: TextStyle(
                                fontSize: 17,
                                color: color,
                                fontWeight: active || tab.highlighted
                                    ? FontWeight.w800
                                    : FontWeight.w400,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 5),
                        AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          height: 3,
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

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: TextField(
        controller: _controller,
        textInputAction: TextInputAction.search,
        onSubmitted: widget.onSubmitted,
        maxLength: 80,
        textAlignVertical: TextAlignVertical.center,
        decoration: InputDecoration(
          counterText: '',
          isDense: true,
          filled: true,
          fillColor: _Palette.searchBg,
          hintText: 'Riz 25 kg en gros, pagne, téléphone…',
          hintStyle: const TextStyle(color: _Palette.textMuted, fontSize: 16),
          prefixIcon: const Icon(Icons.search, color: _Palette.textMuted),
          suffixIcon: IconButton(
            tooltip: 'Rechercher',
            onPressed: () => widget.onSubmitted(_controller.text),
            icon: const Icon(Icons.arrow_forward, color: _Palette.textMuted),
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
// Bannière verte (onglet Recommandés) : commande groupée
// ---------------------------------------------------------------------------
class _GroupBuyBanner extends StatelessWidget {
  const _GroupBuyBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            colors: [Color(0xFF1FA83C), Color(0xFF3CC75A)],
          ),
        ),
        child: Column(
          children: [
            const Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: 'Achetez à 4 · '),
                  TextSpan(
                    text: 'payez moins cher',
                    style: TextStyle(color: Color(0xFFFFF35C)),
                  ),
                ],
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white,
                fontSize: 24,
                fontWeight: FontWeight.w900,
                fontStyle: FontStyle.italic,
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              alignment: WrapAlignment.center,
              spacing: 14,
              runSpacing: 6,
              children: const [
                _BannerPoint('Paiement sécurisé'),
                _BannerPoint('Remboursé si le groupe échoue'),
                _BannerPoint('Livraison suivie'),
              ],
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.groups_2, color: _Palette.green),
                  SizedBox(width: 6),
                  Text(
                    'Voir les achats groupés en cours',
                    style: TextStyle(
                      color: _Palette.green,
                      fontWeight: FontWeight.w700,
                      fontSize: 16,
                    ),
                  ),
                  Icon(Icons.chevron_right, color: _Palette.green),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BannerPoint extends StatelessWidget {
  const _BannerPoint(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(Icons.check_circle_outline, color: Colors.white, size: 16),
        const SizedBox(width: 3),
        Text(label, style: const TextStyle(color: Colors.white, fontSize: 13)),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Grille d'icônes de sous-catégories (5 par ligne)
// ---------------------------------------------------------------------------
class _CategoryIconGrid extends StatelessWidget {
  const _CategoryIconGrid({
    required this.categories,
    required this.selectedId,
    required this.onSelected,
  });

  final List<Map<String, dynamic>> categories;
  final String? selectedId;
  final ValueChanged<String?> onSelected;

  @override
  Widget build(BuildContext context) {
    final visible = categories.take(15).toList();

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(6, 12, 6, 6),
      child: GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: visible.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          mainAxisExtent: 96,
        ),
        itemBuilder: (context, index) {
          final category = visible[index];
          final id = category['id']?.toString();
          final selected = id != null && id == selectedId;
          final image = (category['icon_url'] ?? category['image_url'])
              ?.toString();

          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => onSelected(id),
            child: Column(
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF6F6F6),
                    borderRadius: BorderRadius.circular(8),
                    border: selected
                        ? Border.all(color: _Palette.red, width: 2)
                        : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: image != null && image.startsWith('http')
                      ? Image.network(
                          image,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.category_outlined,
                            color: _Palette.textMuted,
                          ),
                        )
                      : const Icon(
                          Icons.category_outlined,
                          color: _Palette.textMuted,
                        ),
                ),
                const SizedBox(height: 6),
                Text(
                  category['name']?.toString() ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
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

// ---------------------------------------------------------------------------
// Carte produit (grille 2 colonnes)
// ---------------------------------------------------------------------------
class _ProductTile extends StatelessWidget {
  const _ProductTile({
    required this.product,
    required this.imageUrl,
    required this.onAdd,
  });

  final Map<String, dynamic> product;
  final Future<String?> imageUrl;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final num? price = _toNum(product['price']);
    final num? compareAt = _toNum(product['compare_at_price']);
    final hasDiscount = price != null && compareAt != null && compareAt > price;
    final discount = hasDiscount
        ? (((compareAt! - price!) / compareAt) * 100).round()
        : 0;
    final rawShop = product['shops'];
    final shopName = rawShop is Map ? rawShop['name']?.toString() : null;
    final antiWaste = product['is_expirable'] == true;

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onAdd,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: FutureBuilder<String?>(
                future: imageUrl,
                builder: (context, snapshot) {
                  final url = snapshot.data;
                  if (url == null || url.isEmpty) {
                    return const _ImagePlaceholder();
                  }
                  return Image.network(
                    url,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const _ImagePlaceholder(),
                  );
                },
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 0),
              child: Text.rich(
                TextSpan(
                  children: [
                    if (antiWaste)
                      const WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: _Badge('Anti-gaspi', _Palette.green),
                      ),
                    if (antiWaste) const TextSpan(text: ' '),
                    TextSpan(text: product['name']?.toString() ?? 'Produit'),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 15, height: 1.3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
              child: Text(
                hasDiscount
                    ? '−$discount % · ${shopName ?? ''}'
                    : (shopName ?? ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  color: hasDiscount ? _Palette.red : _Palette.textMuted,
                ),
              ),
            ),
            const Spacer(),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 4, 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text.rich(
                      TextSpan(
                        children: [
                          TextSpan(
                            text: price == null ? '—' : _formatXof(price),
                            style: const TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const TextSpan(
                            text: ' FCFA',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (hasDiscount)
                            TextSpan(
                              text: '  ${_formatXof(compareAt!)}',
                              style: const TextStyle(
                                fontSize: 12,
                                color: _Palette.textMuted,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _Palette.red),
                    ),
                  ),
                  SizedBox(
                    width: 34,
                    height: 34,
                    child: IconButton.filled(
                      tooltip: 'Ajouter au panier',
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        backgroundColor: _Palette.red,
                      ),
                      onPressed: onAdd,
                      icon: const Icon(Icons.add, size: 20),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  static num? _toNum(Object? value) {
    if (value is num) return value;
    if (value is String) return num.tryParse(value);
    return null;
  }

  /// 85000 -> « 85 000 » (espace insécable fine comme séparateur).
  static String _formatXof(num value) {
    final digits = value.round().abs().toString();
    final buffer = StringBuffer(value < 0 ? '-' : '');
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) buffer.write(' ');
      buffer.write(digits[i]);
    }
    return buffer.toString();
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.label, this.color);

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        label,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _ImagePlaceholder extends StatelessWidget {
  const _ImagePlaceholder();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Color(0xFFF6F6F6),
      child: Center(
        child: Icon(Icons.image_outlined, size: 48, color: _Palette.textMuted),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Barre de navigation basse : Accueil · Suivis · BONS · Messages · Moi
// ---------------------------------------------------------------------------
class _HomeBottomBar extends StatelessWidget {
  const _HomeBottomBar({
    required this.onFollows,
    required this.onDeals,
    required this.onMessages,
    required this.onAccount,
  });

  final VoidCallback onFollows;
  final VoidCallback onDeals;
  final VoidCallback onMessages;
  final VoidCallback onAccount;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      elevation: 8,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 62,
          child: Row(
            children: [
              const _NavItem(
                icon: Icons.home_rounded,
                label: 'Accueil',
                active: true,
              ),
              _NavItem(
                icon: Icons.add_box_outlined,
                label: 'Suivis',
                onTap: onFollows,
              ),
              Expanded(
                child: InkWell(
                  onTap: onDeals,
                  child: const Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        'BONS',
                        style: TextStyle(
                          color: _Palette.red,
                          fontSize: 26,
                          height: 1,
                          fontWeight: FontWeight.w900,
                          fontStyle: FontStyle.italic,
                          letterSpacing: -0.5,
                        ),
                      ),
                      SizedBox(height: 3),
                      Text(
                        'Mes réductions',
                        style: TextStyle(fontSize: 12, color: Color(0xFF555555)),
                      ),
                    ],
                  ),
                ),
              ),
              _NavItem(
                icon: Icons.chat_bubble_outline,
                label: 'Messages',
                onTap: onMessages,
              ),
              _NavItem(
                icon: Icons.person_outline,
                label: 'Moi',
                onTap: onAccount,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final color = active ? _Palette.red : const Color(0xFF555555);
    return Expanded(
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 12, color: color)),
          ],
        ),
      ),
    );
  }
}
