import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/main_bottom_bar.dart';
import '../../catalog/presentation/widgets/product_illustration.dart';
import '../../catalog/presentation/widgets/rating_summary.dart';
import '../../shop/presentation/shop_logo.dart';
import '../data/suppliers_repository.dart';

/// Page « Vendeurs » façon 1688 : recherche, filtres rapides et une carte
/// par fournisseur avec ses articles phares.
class SuppliersPage extends ConsumerStatefulWidget {
  const SuppliersPage({super.key});

  @override
  ConsumerState<SuppliersPage> createState() => _SuppliersPageState();
}

class _SuppliersPageState extends ConsumerState<SuppliersPage> {
  final _search = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;

  SupplierQuery _query = const SupplierQuery();
  List<Supplier> _items = const [];
  List<String> _cities = const [];
  List<SupplierFamily> _families = const [];
  int _total = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  bool _failed = false;

  /// Numéro de la dernière demande : une réponse plus ancienne est ignorée.
  int _request = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _reload();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _search.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || _loading) return;
    if (_scroll.position.pixels > _scroll.position.maxScrollExtent - 400) {
      _loadMore();
    }
  }

  Future<void> _reload() async {
    final source = ref.read(suppliersSourceProvider);
    final id = ++_request;
    setState(() {
      _loading = true;
      _failed = false;
    });
    if (source == null) {
      setState(() {
        _loading = false;
        _items = const [];
      });
      return;
    }
    try {
      final page = await source.list(_query.copyWith(page: 1));
      if (!mounted || id != _request) return;
      setState(() {
        _items = page.items;
        _total = page.total;
        _hasMore = page.hasMore;
        if (page.cities.isNotEmpty) _cities = page.cities;
        if (page.families.isNotEmpty) _families = page.families;
        _query = _query.copyWith(page: 1);
        _loading = false;
      });
    } catch (_) {
      if (!mounted || id != _request) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  Future<void> _loadMore() async {
    final source = ref.read(suppliersSourceProvider);
    if (source == null) return;
    final id = _request;
    final next = _query.copyWith(page: _query.page + 1);
    setState(() => _loadingMore = true);
    try {
      final page = await source.list(next);
      if (!mounted || id != _request) return;
      final known = {for (final s in _items) s.id};
      setState(() {
        _items = [..._items, ...page.items.where((s) => !known.contains(s.id))];
        _hasMore = page.hasMore;
        _total = page.total;
        _query = next;
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  void _apply(SupplierQuery query) {
    _query = query.copyWith(page: 1);
    _reload();
  }

  void _onKeyword(String value) {
    setState(() {}); // bouton « Effacer »
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      if (value.trim() != _query.keyword.trim()) {
        _apply(_query.copyWith(keyword: value));
      }
    });
  }

  Future<void> _pickFamily() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            ListTile(
              title: const Text('Toutes les catégories'),
              selected: _query.familyId == null,
              onTap: () => Navigator.pop(context, ''),
            ),
            for (final f in _families)
              ListTile(
                title: Text(f.name),
                selected: _query.familyId == f.id,
                onTap: () => Navigator.pop(context, f.id),
              ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    _apply(_query.copyWith(familyId: picked.isEmpty ? null : picked));
  }

  String? _familyName(String? id) {
    for (final f in _families) {
      if (f.id == id) return f.name;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      appBar: AppBar(
        title: const Text('Vendeurs'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(108),
          child: _filters(),
        ),
      ),
      bottomNavigationBar: const MainBottomBar(current: MainTab.vendors),
      body: RefreshIndicator(onRefresh: _reload, child: _body()),
    );
  }

  Widget _filters() {
    final family = _familyName(_query.familyId);
    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Column(
        children: [
          SizedBox(
            height: 44,
            child: TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onChanged: _onKeyword,
              onSubmitted: (v) {
                _debounce?.cancel();
                _apply(_query.copyWith(keyword: v));
              },
              decoration: InputDecoration(
                hintText: 'Chercher un vendeur ou un article',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Effacer',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          _search.clear();
                          _apply(_query.copyWith(keyword: ''));
                        },
                      ),
                isDense: true,
                filled: true,
                fillColor: const Color(0xFFF1F1F1),
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(22),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 40,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                FilterChip(
                  avatar: const Icon(
                    Icons.verified,
                    size: 16,
                    color: AppColors.green,
                  ),
                  label: const Text('Vérifiés uniquement'),
                  selected: _query.verifiedOnly,
                  onSelected: (v) => _apply(_query.copyWith(verifiedOnly: v)),
                ),
                const SizedBox(width: 6),
                InputChip(
                  label: Text(family ?? 'Catégorie'),
                  avatar: const Icon(Icons.category_outlined, size: 16),
                  selected: family != null,
                  onPressed: _families.isEmpty ? null : _pickFamily,
                  onDeleted: family == null
                      ? null
                      : () => _apply(_query.copyWith(familyId: null)),
                ),
                for (final city in _cities) ...[
                  const SizedBox(width: 6),
                  ChoiceChip(
                    label: Text(city),
                    selected: _query.city == city,
                    onSelected: (v) =>
                        _apply(_query.copyWith(city: v ? city : null)),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_failed) {
      return ListView(
        children: [
          const SizedBox(height: 120),
          Center(
            child: TextButton(
              onPressed: _reload,
              child: const Text('Chargement impossible. Réessayer'),
            ),
          ),
        ],
      );
    }
    if (_items.isEmpty) {
      return ListView(
        children: [
          const SizedBox(height: 100),
          const Icon(
            Icons.storefront_outlined,
            size: 48,
            color: AppColors.textMuted,
          ),
          const SizedBox(height: 8),
          Center(
            child: Text(
              _query.hasFilters
                  ? 'Aucun vendeur ne correspond à ces filtres.'
                  : 'Aucun vendeur pour le moment.',
            ),
          ),
          if (_query.hasFilters)
            Center(
              child: TextButton(
                onPressed: () {
                  _search.clear();
                  _apply(const SupplierQuery());
                },
                child: const Text('Effacer les filtres'),
              ),
            ),
        ],
      );
    }
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 760),
        child: ListView.builder(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 16),
          itemCount: _items.length + 2,
          itemBuilder: (context, i) {
            if (i == 0) {
              return Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                child: Text(
                  _total == 1 ? '1 vendeur' : '$_total vendeurs',
                  style: const TextStyle(
                    color: AppColors.textMuted,
                    fontSize: 13,
                  ),
                ),
              );
            }
            if (i == _items.length + 1) {
              if (_loadingMore) {
                return const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              return _hasMore
                  ? Center(
                      child: TextButton(
                        onPressed: _loadMore,
                        child: const Text('Voir plus de vendeurs'),
                      ),
                    )
                  : const SizedBox.shrink();
            }
            final supplier = _items[i - 1];
            return SupplierCard(
              supplier: supplier,
              onOpen: () => context.push('/vendeurs/${supplier.id}'),
              onProduct: (p) => context.push('/product/${p.id}'),
            );
          },
        ),
      ),
    );
  }
}

/// Carte d'un fournisseur : logo, nom, badge, ville, note, articles phares.
class SupplierCard extends StatelessWidget {
  const SupplierCard({
    super.key,
    required this.supplier,
    required this.onOpen,
    this.onProduct,
  });

  final Supplier supplier;
  final VoidCallback onOpen;
  final void Function(SupplierProduct product)? onProduct;

  @override
  Widget build(BuildContext context) {
    final s = supplier;
    final place = supplierPlace(s.city, s.area);
    final details = [
      supplierYearsLabel(s.yearsActive),
      if (s.mainCategory != null) s.mainCategory!,
    ].join(' · ');
    return Card(
      color: Colors.white,
      margin: const EdgeInsets.only(bottom: 10),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      width: 52,
                      height: 52,
                      color: const Color(0xFFF1F1F1),
                      child: ShopLogoImage(
                        raw: s.logoUrl ?? '',
                        width: 52,
                        height: 52,
                        fallback: const Icon(
                          Icons.storefront_outlined,
                          size: 26,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            if (s.verified) ...[
                              const SizedBox(width: 6),
                              const VerifiedBadge(),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        RatingSummary(
                          rating: s.rating,
                          count: s.reviewsCount,
                          size: 13,
                          textStyle: const TextStyle(
                            fontSize: 12,
                            color: Color(0xFF555555),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          details,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textMuted,
                          ),
                        ),
                        if (place != null) ...[
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              const Icon(
                                Icons.place_outlined,
                                size: 14,
                                color: AppColors.textMuted,
                              ),
                              const SizedBox(width: 2),
                              Expanded(
                                child: Text(
                                  place,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.textMuted,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right, color: AppColors.textMuted),
                ],
              ),
              if (s.products.isNotEmpty) ...[
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var i = 0; i < 3; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      Expanded(
                        child: i < s.products.length
                            ? _ProductTile(
                                product: s.products[i],
                                onTap: onProduct == null
                                    ? null
                                    : () => onProduct!(s.products[i]),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ],
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Pastille verte « Vérifié » (entreprise contrôlée par l'équipe).
class VerifiedBadge extends StatelessWidget {
  const VerifiedBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppColors.greenSoft,
        borderRadius: BorderRadius.circular(10),
      ),
      child: const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.verified, size: 13, color: AppColors.green),
          SizedBox(width: 3),
          Text(
            'Vérifié',
            style: TextStyle(
              fontSize: 11,
              color: AppColors.greenDark,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _ProductTile extends ConsumerWidget {
  const _ProductTile({required this.product, this.onTap});

  final SupplierProduct product;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final catalog = ref.watch(catalogRepositoryProvider);
    final path = product.imagePath;
    final wholesale = wholesaleLabel(product, amountText);
    final fallback = ProductIllustration(name: product.name, compact: true);
    return InkWell(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: path == null || catalog == null
                  ? fallback
                  : FutureBuilder<String?>(
                      future: catalog.productImageUrl(path),
                      builder: (context, snap) {
                        final url = snap.data;
                        if (url == null) return fallback;
                        return Image.network(
                          url,
                          fit: BoxFit.cover,
                          semanticLabel: product.name,
                          errorBuilder: (_, _, _) => fallback,
                        );
                      },
                    ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${amountText(product.price)} F',
            maxLines: 1,
            style: const TextStyle(
              color: AppColors.red,
              fontWeight: FontWeight.w800,
              fontSize: 14,
            ),
          ),
          Text(
            moqLabel(product.minOrderQty),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: Color(0xFF555555)),
          ),
          if (wholesale != null)
            Text(
              wholesale,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11, color: AppColors.greenDark),
            ),
        ],
      ),
    );
  }
}
