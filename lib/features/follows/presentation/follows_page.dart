import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/widgets/main_bottom_bar.dart';
import '../../catalog/data/catalog_repository.dart';
import '../../catalog/presentation/widgets/product_grid.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/follows_repository.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../../core/format/error_text.dart';

final followsRepositoryProvider = Provider<FollowsRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : FollowsRepository(client);
});

/// « Mes suivis » : produits favoris et boutiques suivies.
class MyFollowsPage extends ConsumerStatefulWidget {
  const MyFollowsPage({super.key, this.initialTab = 0});

  /// 0 : articles favoris ; 1 : boutiques suivies (`/mes-suivis?onglet=boutiques`).
  final int initialTab;

  @override
  ConsumerState<MyFollowsPage> createState() => _MyFollowsPageState();
}

class _MyFollowsPageState extends ConsumerState<MyFollowsPage> {
  late int _tab = widget.initialTab == 1 ? 1 : 0;
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() {
    final repo = ref.read(followsRepositoryProvider);

    if (repo == null) return Future.value(const []);

    return _tab == 0
        ? repo.favoriteProducts()
        : repo.followedShops();
  }

  void _changeTab(int tab) {
    setState(() {
      _tab = tab;
      _future = _load();
    });
  }

  Future<void> _removeProduct(String id) async {
    final repo = ref.read(followsRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.toggleProductFavorite(id);
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (error) {
      _showError(error);
    }
  }

  Future<void> _removeShop(String id) async {
    final repo = ref.read(followsRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.toggleShopFollow(id);
      if (!mounted) return;
      setState(() => _future = _load());
    } catch (error) {
      _showError(error);
    }
  }

  void _showError(Object error) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Opération impossible. ${friendlyError(error)}',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(supabaseProvider)?.auth.currentUser != null;

    if (!signedIn) {
      return const SignInRequiredScaffold(
        title: 'Suivis',
        message: 'Connectez-vous pour voir vos favoris et suivis.',
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Mes suivis'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(
                  value: 0,
                  icon: Icon(Icons.favorite_outline),
                  label: Text('Favoris'),
                ),
                ButtonSegment(
                  value: 1,
                  icon: Icon(Icons.storefront_outlined),
                  label: Text('Boutiques'),
                ),
              ],
              selected: {_tab},
              onSelectionChanged: (value) {
                if (value.isNotEmpty) _changeTab(value.first);
              },
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
                }

                if (snapshot.hasError) {
                  return Center(
                    child: Text(
                      friendlyError(snapshot.error),
                    ),
                  );
                }

                final items =
                    snapshot.data ?? const <Map<String, dynamic>>[];

                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      _tab == 0
                          ? 'Aucun produit favori.'
                          : 'Aucune boutique suivie.',
                    ),
                  );
                }

                return RefreshIndicator(
                  onRefresh: () async {
                    setState(() => _future = _load());
                    await _future;
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
                    itemCount: items.length,
                    separatorBuilder: (_, _) =>
                        const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final item = items[index];

                      if (_tab == 0) {
                        return Card(
                          child: ListTile(
                            onTap: () => context.push(
                                '/product/${item['product_id']}'),
                            leading: ProductThumb(
                              productId: item['product_id']?.toString(),
                              fallback: Icons.favorite,
                            ),
                            title: Text(
                              item['name']?.toString() ?? 'Produit',
                            ),
                            subtitle: Text(
                              fcfaText(item['price']),
                            ),
                            trailing: IconButton(
                              onPressed: () => _removeProduct(
                                item['product_id'].toString(),
                              ),
                              icon: const Icon(Icons.favorite),
                            ),
                          ),
                        );
                      }

                      return Card(
                        child: ListTile(
                          onTap: () =>
                              context.push('/boutique/${item['shop_id']}'),
                          leading: ProductThumb(
                            imagePath: item['logo_url']?.toString(),
                            fallback: Icons.storefront_outlined,
                          ),
                          title: Text(
                            item['name']?.toString() ?? 'Boutique',
                          ),
                          subtitle: Text(
                            item['description']?.toString() ?? '',
                          ),
                          trailing: IconButton(
                            onPressed: () => _removeShop(
                              item['shop_id'].toString(),
                            ),
                            icon: const Icon(Icons.favorite),
                          ),
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}


/// Onglet « Suivis » : boutiques à découvrir, chacune avec ses meilleurs
/// produits classés, et un accès à « Mes suivis ».
class FollowsPage extends ConsumerStatefulWidget {
  const FollowsPage({super.key});

  @override
  ConsumerState<FollowsPage> createState() => _FollowsPageState();
}

class _FollowsPageState extends ConsumerState<FollowsPage> {
  static const _red = AppColors.red;
  late Future<List<ShopShowcase>> _future = _load();
  final Set<String> _followed = {};
  final Set<String> _busy = {};

  Future<List<ShopShowcase>> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    final repo = ref.read(followsRepositoryProvider);
    final signedIn = ref.read(supabaseProvider)?.auth.currentUser != null;
    var already = <String>{};
    if (repo != null && signedIn) {
      try {
        already = {
          for (final s in await repo.followedShops()) s['shop_id'].toString(),
        };
      } catch (_) {}
    }
    _followed
      ..clear()
      ..addAll(already);
    return catalog.discoverShops(exclude: already);
  }

  Future<void> _follow(String shopId) async {
    final signedIn = ref.read(supabaseProvider)?.auth.currentUser != null;
    if (!signedIn) {
      context.push('/auth');
      return;
    }
    final repo = ref.read(followsRepositoryProvider);
    if (repo == null || _busy.contains(shopId)) return;
    setState(() => _busy.add(shopId));
    try {
      await repo.toggleShopFollow(shopId);
      if (!mounted) return;
      setState(() {
        if (!_followed.remove(shopId)) _followed.add(shopId);
      });
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Action impossible. Réessayez.')),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(shopId));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF4F4F4),
      bottomNavigationBar: const MainBottomBar(current: MainTab.follows),
      body: RefreshIndicator(
        onRefresh: () async {
          final next = _load();
          setState(() => _future = next);
          await next;
        },
        child: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Container(
                color: Colors.white,
                padding: EdgeInsets.fromLTRB(
                    16, MediaQuery.paddingOf(context).top + 14, 16, 12),
                child: const Column(
                  children: [
                    Text('Suivis',
                        style: TextStyle(fontSize: 21, fontWeight: FontWeight.w800)),
                    SizedBox(height: 4),
                    Text('Des boutiques qui pourraient vous plaire',
                        style: TextStyle(color: Color(0xFF757575))),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Material(
                color: Colors.white,
                child: InkWell(
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const MyFollowsPage()),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.fromLTRB(16, 14, 12, 14),
                    child: Row(
                      children: [
                        Icon(Icons.add_box, color: _red, size: 28),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text('Mes suivis',
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                        ),
                        Text('Voir tout', style: TextStyle(color: Color(0xFF9E9E9E))),
                        Icon(Icons.chevron_right, color: Color(0xFF9E9E9E)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            FutureBuilder<List<ShopShowcase>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(32),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  );
                }
                final shops = snap.data ?? const <ShopShowcase>[];
                if (snap.hasError || shops.isEmpty) {
                  return SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Text(
                        snap.hasError
                            ? 'Les boutiques n’ont pas pu être chargées.'
                            : 'Vous suivez déjà toutes les boutiques.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  );
                }
                return SliverList.builder(
                  itemCount: shops.length,
                  itemBuilder: (context, i) {
                    final s = shops[i];
                    final id = s.shop['id'].toString();
                    return _ShopShowcaseCard(
                      showcase: s,
                      followed: _followed.contains(id),
                      busy: _busy.contains(id),
                      onFollow: () => _follow(id),
                    );
                  },
                );
              },
            ),
            const SliverToBoxAdapter(child: SizedBox(height: 16)),
          ],
        ),
      ),
    );
  }
}

class _ShopShowcaseCard extends ConsumerWidget {
  const _ShopShowcaseCard({
    required this.showcase,
    required this.followed,
    required this.busy,
    required this.onFollow,
  });

  final ShopShowcase showcase;
  final bool followed;
  final bool busy;
  final VoidCallback onFollow;

  static const _red = AppColors.red;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final shop = showcase.shop;
    final name = shop['name']?.toString() ?? 'Boutique';
    final logo = shop['logo_url']?.toString() ?? '';
    final catalog = ref.read(catalogRepositoryProvider);
    return Container(
      margin: const EdgeInsets.only(top: 10),
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                onTap: () => context.push('/boutique/${shop['id']}'),
                child: Container(
                  width: 48,
                  height: 48,
                  clipBehavior: Clip.antiAlias,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.redSoft,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFEEEEEE)),
                  ),
                  child: logo.startsWith('http')
                      ? Image.network(logo, fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const Icon(Icons.storefront, color: _red))
                      : const Icon(Icons.storefront, color: _red),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  onTap: () => context.push('/boutique/${shop['id']}'),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(
                        showcase.sold > 0
                            ? 'Boutique vérifiée · ${formatSoldCount(showcase.sold)} vendus'
                            : 'Boutique vérifiée · Nouvelle boutique',
                        style: const TextStyle(color: Color(0xFF757575), fontSize: 13),
                      ),
                    ],
                  ),
                ),
              ),
              OutlinedButton(
                onPressed: busy ? null : onFollow,
                style: OutlinedButton.styleFrom(
                  foregroundColor: followed ? const Color(0xFF757575) : _red,
                  side: BorderSide(color: followed ? const Color(0xFFBDBDBD) : _red),
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                ),
                child: Text(followed ? 'Suivie' : '+ Suivre'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: showcase.products.length,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 8,
              childAspectRatio: 0.78,
            ),
            itemBuilder: (context, i) {
              final p = showcase.products[i];
              final path = firstProductImagePath(p);
              return InkWell(
                onTap: () => context.push('/product/${p['id']}'),
                child: Column(
                  children: [
                    Expanded(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: FutureBuilder<String?>(
                              future: path == null || catalog == null
                                  ? Future.value(null)
                                  : catalog.productImageUrl(path),
                              builder: (context, snap) {
                                final url = snap.data;
                                if (url == null || url.isEmpty) {
                                  return Container(
                                    color: const Color(0xFFF3F3F3),
                                    child: const Icon(Icons.image_outlined,
                                        color: Color(0xFFBDBDBD)),
                                  );
                                }
                                return Image.network(url,
                                    fit: BoxFit.cover, cacheWidth: 300);
                              },
                            ),
                          ),
                          Positioned(
                            top: 0,
                            right: 4,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: i < 3 ? AppColors.yellow : const Color(0xFFE0E0E0),
                                borderRadius: const BorderRadius.vertical(
                                    bottom: Radius.circular(6)),
                              ),
                              child: Text('${i + 1}',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w800,
                                      color: i < 3 ? AppColors.yellowText : const Color(0xFF616161))),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(fcfaText(p['price']),
                        maxLines: 1,
                        style: const TextStyle(
                            color: _red, fontWeight: FontWeight.w700, fontSize: 14)),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
