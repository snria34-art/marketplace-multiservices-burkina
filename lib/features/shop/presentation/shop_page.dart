import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import '../../follows/presentation/follows_page.dart'
    show followsRepositoryProvider;
import '../../shop_chat/presentation/shop_chat_pages.dart' show contactShop;

/// Page publique d'une boutique : présentation, produits, suivre, écrire.
/// Aucun numéro de téléphone n'est affiché : on écrit à la boutique par la
/// messagerie de la plateforme.
class ShopPage extends ConsumerStatefulWidget {
  const ShopPage({super.key, required this.shopId});

  final String shopId;

  @override
  ConsumerState<ShopPage> createState() => _ShopPageState();
}

class _ShopData {
  const _ShopData(this.shop, this.products, this.following);
  final Map<String, dynamic>? shop;
  final List<Map<String, dynamic>> products;
  final bool following;
}

class _ShopPageState extends ConsumerState<ShopPage> {
  late Future<_ShopData> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ShopData> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const _ShopData(null, [], false);

    final shop = await client
        .from('shops')
        .select('id,name,description,logo_url,cover_url,address,status')
        .eq('id', widget.shopId)
        .maybeSingle();
    if (shop == null) return const _ShopData(null, [], false);

    final rows = await client
        .from('products')
        .select(
          'id,shop_id,category_id,name,slug,description,price,compare_at_price,'
          'group_price,group_target,status,is_expirable,expiry_date,created_at,'
          'shops(name,status),product_images(storage_path,sort_order,alt_text),'
          'product_sales_stats(sold_total,sold_7d,reviews_count,rating_avg)',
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

    return _ShopData(
      Map<String, dynamic>.from(shop),
      [for (final r in rows as List) Map<String, dynamic>.from(r as Map)],
      following,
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
    return Scaffold(
      appBar: AppBar(title: const Text('Boutique')),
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
          final description = shop['description']?.toString() ?? '';
          final address = shop['address']?.toString() ?? '';

          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Container(
                    color: Colors.white,
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 30,
                              backgroundImage:
                                  logo.startsWith('http') ? NetworkImage(logo) : null,
                              child: logo.startsWith('http')
                                  ? null
                                  : const Icon(Icons.storefront_outlined, size: 30),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(name,
                                  style: const TextStyle(
                                      fontSize: 20, fontWeight: FontWeight.w700)),
                            ),
                          ],
                        ),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(description),
                        ],
                        if (address.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              const Icon(Icons.place_outlined, size: 18),
                              const SizedBox(width: 4),
                              Expanded(child: Text(address)),
                            ],
                          ),
                        ],
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _toggleFollow,
                                icon: Icon(data.following
                                    ? Icons.check
                                    : Icons.add),
                                label: Text(data.following ? 'Suivie' : 'Suivre'),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: OutlinedButton.icon(
                                onPressed: () {
                                  if (!_loggedIn()) return;
                                  contactShop(context, ref,
                                      shopId: widget.shopId, shopName: name);
                                },
                                icon: const Icon(Icons.chat_bubble_outline),
                                label: const Text('Écrire'),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                if (data.products.isEmpty)
                  const SliverFillRemaining(
                    hasScrollBody: false,
                    child: Center(child: Text('Aucun produit pour le moment.')),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.all(6),
                    sliver: SliverLayoutBuilder(
                      builder: (context, constraints) {
                        const gap = 6.0;
                        final columns =
                            constraints.crossAxisExtent >= 700 ? 3 : 2;
                        final width =
                            (constraints.crossAxisExtent - gap * (columns - 1)) /
                                columns;
                        return SliverGrid(
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: columns,
                            crossAxisSpacing: gap,
                            mainAxisSpacing: gap,
                            mainAxisExtent: width + 112,
                          ),
                          delegate: SliverChildBuilderDelegate(
                            (context, index) {
                              final product = data.products[index];
                              final path = firstProductImagePath(product);
                              return ProductTile(
                                product: product,
                                imageUrl: path == null || catalog == null
                                    ? Future.value(null)
                                    : catalog.productImageUrl(path),
                                onOpen: () => context
                                    .push('/product/${product['id']}'),
                                onAdd: () =>
                                    addProductToCart(context, ref, product),
                              );
                            },
                            childCount: data.products.length,
                          ),
                        );
                      },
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
