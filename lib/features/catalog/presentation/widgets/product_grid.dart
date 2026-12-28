import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/providers/repository_providers.dart';
import 'favorite_heart.dart';
import 'product_illustration.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/format/error_text.dart';

class _P {
  static const red = AppColors.red;
  static const green = AppColors.green;
  static const textMuted = AppColors.textMuted;
}

/// Nombre d'unités vendues (statistiques publiques recalculées toutes les 30 min).
int soldCountOf(Map<String, dynamic> product) {
  final raw = product['product_sales_stats'];
  final stats = raw is List ? (raw.isEmpty ? null : raw.first) : raw;
  if (stats is! Map) return 0;
  final value = stats['sold_total'];
  return value is num ? value.toInt() : int.tryParse('$value') ?? 0;
}

/// 1 234 → « 1 234 » ; 12 500 → « 12,5 k » ; 1 200 000 → « 1,2 M ».
/// « 1 vendu », « 12 vendus », « 1,2 k vendus ».
String soldLabel(int value) => value == 1 ? '1 vendu' : '${formatSoldCount(value)} vendus';

String formatSoldCount(int value) {
  String one(double v) {
    final text = v.toStringAsFixed(v >= 100 ? 0 : 1);
    return text.endsWith('.0')
        ? text.substring(0, text.length - 2)
        : text.replaceAll('.', ',');
  }

  if (value >= 1000000) return '${one(value / 1000000)} M';
  if (value >= 10000) return '${one(value / 1000)} k';
  if (value >= 1000) {
    final s = value.toString();
    return '${s.substring(0, s.length - 3)} ${s.substring(s.length - 3)}';
  }
  return '$value';
}

/// Image principale d'un produit (la plus petite valeur de sort_order,
/// hors images de description).
String? firstProductImagePath(Map<String, dynamic> product) {
  final raw = product['product_images'];
  if (raw is! List || raw.isEmpty) return null;
  final all = raw.whereType<Map>().toList()
    ..sort((a, b) => ((a['sort_order'] as num?) ?? 0)
        .compareTo((b['sort_order'] as num?) ?? 0));
  // Les images de description (rôle DETAIL) ne servent pas de vignette.
  final photos = all.where((i) => i['image_role']?.toString() != 'DETAIL').toList();
  final images = photos.isEmpty ? all : photos;
  return images.isEmpty ? null : images.first['storage_path']?.toString();
}

/// Ajout au panier partagé ; renvoie vers la connexion si nécessaire.
Future<void> addProductToCart(
  BuildContext context,
  WidgetRef ref,
  Map<String, dynamic> product,
) async {
  final cart = ref.read(cartRepositoryProvider);
  final client = ref.read(supabaseProvider);
  if (client == null || cart == null || client.auth.currentUser == null) {
    context.push('/auth');
    return;
  }
  final messenger = ScaffoldMessenger.of(context);
  try {
    await cart.addToCart(productId: product['id'].toString());
    messenger.showSnackBar(
      const SnackBar(content: Text('Produit ajouté au panier.')),
    );
  } catch (error) {
    final text = error.toString();
    if (text.contains('variant_required')) {
      // Taille, couleur… à choisir sur la fiche produit.
      messenger.showSnackBar(
        const SnackBar(content: Text('Choisissez d’abord la taille ou le modèle.')),
      );
      if (context.mounted) context.push('/product/${product['id']}');
      return;
    }
    messenger.showSnackBar(
      SnackBar(content: Text(cartErrorMessage(text))),
    );
  }
}

/// Messages clairs pour les refus du panier.
String cartErrorMessage(String error) {
  if (error.contains('shop_on_vacation')) {
    return 'Cette boutique est en pause : commande impossible pour le moment.';
  }
  if (error.contains('insufficient_stock') || error.contains('insufficient_inventory')) {
    return 'Stock insuffisant pour cette quantité.';
  }
  if (error.contains('product_unavailable')) return 'Ce produit n’est plus disponible.';
  if (error.contains('variant_required')) return 'Choisissez d’abord la taille ou le modèle.';
  return 'Impossible d’ajouter le produit. ${friendlyError(error)}';
}

/// Fil « Pour vous » à placer en fin de page (Moi, suivi, fiche produit…).
/// Il se charge par pages de 20 quand on arrive en bas, sans contrôleur.
class RecommendedProductsSliver extends ConsumerStatefulWidget {
  const RecommendedProductsSliver({
    super.key,
    this.title = 'Pour vous',
    this.excludeProductId,
  });

  final String title;
  final String? excludeProductId;

  @override
  ConsumerState<RecommendedProductsSliver> createState() =>
      _RecommendedProductsSliverState();
}

class _RecommendedProductsSliverState
    extends ConsumerState<RecommendedProductsSliver> {
  static const _pageSize = 20;
  static const _maxItems = 200;

  final List<Map<String, dynamic>> _items = [];
  bool _loading = false;
  bool _hasMore = true;
  bool _failed = false;
  int _offset = 0;

  @override
  void initState() {
    super.initState();
    _loadMore();
  }

  Future<void> _loadMore() async {
    if (_loading || !_hasMore) return;
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) {
      setState(() => _hasMore = false);
      return;
    }
    setState(() => _loading = true);
    try {
      // « Pour vous » personnalisé, ou produits similaires sur une fiche.
      final rows = await catalog.recommended(
        productId: widget.excludeProductId,
        offset: _offset,
        limit: _pageSize,
      );
      _offset += rows.length;
      if (!mounted) return;
      setState(() {
        _items.addAll(
          rows.where((r) => r['id']?.toString() != widget.excludeProductId),
        );
        _hasMore = rows.length == _pageSize && _items.length < _maxItems;
        _failed = false;
      });
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_items.isEmpty && !_loading) {
      return const SliverToBoxAdapter(child: SizedBox.shrink());
    }
    final catalog = ref.read(catalogRepositoryProvider);

    return SliverMainAxisGroup(
      slivers: [
        if (widget.title.isEmpty)
          const SliverToBoxAdapter(child: SizedBox(height: 8))
        else
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.favorite, color: _P.red, size: 22),
                const SizedBox(width: 6),
                Text(
                  widget.title,
                  style: const TextStyle(
                    color: _P.red,
                    fontSize: 19,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
        SliverLayoutBuilder(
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
                  // Arrivé près de la fin : on charge la suite.
                  if (index >= _items.length - 4 && _hasMore && !_failed) {
                    WidgetsBinding.instance
                        .addPostFrameCallback((_) => _loadMore());
                  }
                  final product = _items[index];
                  final path = firstProductImagePath(product);
                  return ProductTile(
                    product: product,
                    imageUrl: path == null || catalog == null
                        ? Future.value(null)
                        : catalog.productImageUrl(path),
                    onOpen: () =>
                        context.push('/product/${product['id']}'),
                    onAdd: () => addProductToCart(context, ref, product),
                  );
                },
                childCount: _items.length,
              ),
            );
          },
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Center(
              child: _loading
                  ? const CircularProgressIndicator(color: _P.red)
                  : _failed
                      ? TextButton(
                          onPressed: _loadMore,
                          child: const Text('Réessayer'),
                        )
                      : const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// Carte produit (grille 2 colonnes)
// ---------------------------------------------------------------------------
class ProductTile extends StatelessWidget {
  const ProductTile({
    super.key,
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
    final num? price = _toNum(product['price']);
    final num? compareAt = _toNum(product['compare_at_price']);
    final hasDiscount = price != null && compareAt != null && compareAt > price;
    final discount = hasDiscount
        ? (((compareAt - price) / compareAt) * 100).round()
        : 0;
    final rawShop = product['shops'];
    final shopName = rawShop is Map ? rawShop['name']?.toString() : null;
    final antiWaste = product['is_expirable'] == true;
    final sold = soldCountOf(product);

    return Material(
      color: Colors.white,
      child: InkWell(
        onTap: onOpen,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  _tileImage(),
                  if (product['id'] != null)
                    Positioned(
                      top: 6,
                      right: 6,
                      child: FavoriteHeart(productId: '${product['id']}'),
                    ),
                ],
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
                        child: _Badge('Anti-gaspi', _P.green),
                      ),
                    if (antiWaste) const TextSpan(text: ' '),
                    TextSpan(text: product['name']?.toString() ?? 'Produit'),
                  ],
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, height: 1.3),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 3, 8, 0),
              child: Text(
                [
                  if (hasDiscount) '−$discount %',
                  // Preuve sociale, comme les grandes plateformes.
                  if (sold > 0) soldLabel(sold),
                  if (sold == 0 && shopName != null) shopName,
                ].join(' · '),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12,
                  color: hasDiscount || sold > 0 ? _P.red : _P.textMuted,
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
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const TextSpan(
                            text: ' FCFA',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (hasDiscount)
                            TextSpan(
                              text: '  ${_formatXof(compareAt)}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: _P.textMuted,
                                decoration: TextDecoration.lineThrough,
                              ),
                            ),
                        ],
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: _P.red),
                    ),
                  ),
                  SizedBox(
                    width: 30,
                    height: 30,
                    child: IconButton.filled(
                      tooltip: 'Ajouter au panier',
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        backgroundColor: _P.red,
                      ),
                      onPressed: onAdd,
                      icon: const Icon(Icons.add, size: 18),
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

  /// Photo de la carte (ou illustration si elle manque).
  Widget _tileImage() => FutureBuilder<String?>(
                future: imageUrl,
                builder: (context, snapshot) {
                  final url = snapshot.data;
                  final name = product['name']?.toString() ?? '';
                  if (url == null || url.isEmpty) {
                    return ProductIllustration(name: name);
                  }
                  return Image.network(
                    url,
                    fit: BoxFit.cover,
                    // Décodage réduit : évite de charger en mémoire les photos complètes de la grille.
                    cacheWidth: 600,
                    errorBuilder: (_, _, _) => ProductIllustration(name: name),
                  );
                },
              );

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

/// Petite vignette : photo du produit (première image) ou image donnée
/// (logo de boutique) ; icône si aucune image n'est disponible.
class ProductThumb extends ConsumerStatefulWidget {
  const ProductThumb({
    super.key,
    this.productId,
    this.imagePath,
    required this.fallback,
    this.size = 52,
  });

  final double size;

  final String? productId;
  final String? imagePath;
  final IconData fallback;

  @override
  ConsumerState<ProductThumb> createState() => _ProductThumbState();
}

class _ProductThumbState extends ConsumerState<ProductThumb> {
  late final Future<String?> _future = _url();

  String? get productId => widget.productId;
  String? get imagePath => widget.imagePath;
  IconData get fallback => widget.fallback;

  Future<String?> _url() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return null;
    var path = imagePath?.trim() ?? '';
    if (path.isEmpty && productId != null) {
      final rows = await ref
          .read(supabaseProvider)
          ?.from('product_images')
          .select('storage_path,sort_order,image_role')
          .eq('product_id', productId!)
          .order('sort_order')
          .limit(5);
      if (rows != null && rows.isNotEmpty) {
        path = firstProductImagePath({'product_images': rows}) ?? '';
      }
    }
    if (path.isEmpty) return null;
    return catalog.productImageUrl(path);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: FutureBuilder<String?>(
          future: _future,
          builder: (_, snap) {
            final url = snap.data;
            if (url == null) {
              return Container(
                color: AppColors.redSoft,
                alignment: Alignment.center,
                child: Icon(fallback, color: AppColors.red),
              );
            }
            return Image.network(
              url,
              fit: BoxFit.cover,
              cacheWidth: 156,
              errorBuilder: (_, _, _) => Icon(fallback, color: AppColors.red),
            );
          },
        ),
      ),
    );
  }
}
