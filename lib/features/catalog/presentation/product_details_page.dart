import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../group_buy/data/group_buy_repository.dart';

class ProductDetailsPage extends ConsumerStatefulWidget {
  const ProductDetailsPage({super.key, required this.productId});

  final String productId;

  @override
  ConsumerState<ProductDetailsPage> createState() => _ProductDetailsPageState();
}

class _ProductDetailsPageState extends ConsumerState<ProductDetailsPage> {
  late Future<_ProductDetailsData> _future;
  int _imageIndex = 0;
  bool _working = false;
  RealtimeChannel? _groupChannel;
  SupabaseClient? _client;

  @override
  void initState() {
    super.initState();
    _client = ref.read(supabaseProvider);
    _future = _load();
    _startGroupBuyRealtime();
  }

  void _startGroupBuyRealtime() {
    final client = _client;
    if (client == null) return;
    try {
      _groupChannel = client
          .channel('product-group-buys-${widget.productId}')
          .onPostgresChanges(
            event: PostgresChangeEvent.all,
            schema: 'public',
            table: 'group_buys',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'product_id',
              value: widget.productId,
            ),
            callback: (_) {
              if (mounted) setState(() => _future = _load());
            },
          )
          .subscribe();
    } catch (_) {
      // Product details still works with manual reload if Realtime is unavailable.
    }
  }

  Future<void> _removeGroupChannelSafely(
    SupabaseClient client,
    RealtimeChannel channel,
  ) async {
    try {
      await client.removeChannel(channel);
    } catch (_) {
      // Channel cleanup is best-effort while leaving product details.
    }
  }

  @override
  void dispose() {
    final client = _client;
    final channel = _groupChannel;
    _groupChannel = null;
    if (client != null && channel != null) {
      unawaited(_removeGroupChannelSafely(client, channel));
    }
    super.dispose();
  }

  Future<_ProductDetailsData> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    final client = ref.read(supabaseProvider);
    if (catalog == null || client == null) {
      throw StateError('Catalogue indisponible.');
    }

    final product = await catalog.product(widget.productId);
    if (product == null) throw StateError('Cet article n’est plus disponible.');

    final images = <String>[];
    final rawImages = product['product_images'];
    if (rawImages is List) {
      final sorted = rawImages.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        ..sort((a, b) => (int.tryParse(a['sort_order']?.toString() ?? '') ?? 0)
            .compareTo(int.tryParse(b['sort_order']?.toString() ?? '') ?? 0));
      for (final image in sorted) {
        final path = image['storage_path']?.toString();
        if (path == null || path.isEmpty) continue;
        final url = await catalog.productImageUrl(path);
        if (url != null && url.isNotEmpty) images.add(url);
      }
    }

    final groups = await GroupBuyRepository(client).active(
      productId: widget.productId,
    );

    var reviews = <Map<String, dynamic>>[];
    try {
      final rows = await client
          .from('reviews')
          .select('id,rating,body,created_at')
          .eq('product_id', widget.productId)
          .eq('status', 'PUBLISHED')
          .order('created_at', ascending: false)
          .limit(40);
      reviews = (rows as List)
          .map((row) => Map<String, dynamic>.from(row as Map))
          .toList();
    } catch (_) {
      // Product details remain available if public reviews are temporarily unavailable.
    }

    return _ProductDetailsData(
      product: product,
      images: images,
      groupBuys: groups,
      reviews: reviews,
    );
  }

  Future<void> _addToCart() async {
    final client = ref.read(supabaseProvider);
    final cart = ref.read(cartRepositoryProvider);
    if (client?.auth.currentUser == null || cart == null) {
      if (mounted) context.push('/auth');
      return;
    }

    setState(() => _working = true);
    try {
      await cart.addToCart(productId: widget.productId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Produit ajouté au panier.')),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajout au panier impossible. Réessayez.')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _orderAtGroupPrice(String groupBuyId) async {
    final client = ref.read(supabaseProvider);
    final cart = ref.read(cartRepositoryProvider);
    if (client?.auth.currentUser == null || cart == null) {
      if (mounted) context.push('/auth');
      return;
    }

    setState(() => _working = true);
    try {
      final existingCart = await cart.activeCart();
      final existingItems = existingCart?['items'];
      if (existingItems is List && existingItems.any((raw) {
        if (raw is! Map) return true;
        return raw['product_id']?.toString() != widget.productId;
      })) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pour bénéficier du prix groupé, finalisez d’abord les autres articles du panier.',
            ),
          ),
        );
        return;
      }

      await cart.addToCart(productId: widget.productId);
      final activeCart = await cart.activeCart();
      if (!mounted) return;
      if (activeCart == null || activeCart['id'] == null) {
        throw StateError('Le panier n’a pas pu être préparé.');
      }

      final rawItems = activeCart['items'];
      final items = rawItems is List ? rawItems : const [];
      final containsOtherProduct = items.any((raw) {
        if (raw is! Map) return true;
        return raw['product_id']?.toString() != widget.productId;
      });
      if (containsOtherProduct) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Pour sécuriser le prix groupé, finalisez d’abord les autres articles de votre panier.',
            ),
          ),
        );
        return;
      }

      context.push(
        '/checkout/${activeCart['id']}?groupBuyId=$groupBuyId',
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Commande groupée impossible : $error')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _shareProduct(Map<String, dynamic> product) async {
    final origin = Uri.base.origin;
    final base = origin.startsWith('http')
        ? origin
        : 'https://marketplace-multiservices-burkina.vercel.app';
    final link = Uri.parse(base)
        .replace(path: '/products/${widget.productId}')
        .toString();
    final name = product['name']?.toString() ?? 'cet article';
    final message =
        'Découvrez $name sur Marketplace Multiservices Burkina : $link';

    await Clipboard.setData(ClipboardData(text: message));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Lien du produit copié. Vous pouvez le partager.')),
    );

    final whatsapp = Uri.https('wa.me', '/', {'text': message});
    try {
      await launchUrl(whatsapp, mode: LaunchMode.externalApplication);
    } catch (_) {
      // The link remains copied even when WhatsApp is not installed.
    }
  }

  Widget _reviewsSection(List<Map<String, dynamic>> reviews) {
    final total = reviews.length;
    final average = total == 0
        ? 0.0
        : reviews.fold<double>(
              0,
              (sum, review) =>
                  sum + (int.tryParse(review['rating']?.toString() ?? '') ?? 0),
            ) /
            total;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Avis clients', style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          if (total == 0)
            const Text(
              'Aucun avis publié pour le moment. Les avis vérifiés apparaîtront ici après modération.',
            )
          else ...[
            Row(
              children: [
                Text(
                  average.toStringAsFixed(1),
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                ),
                const SizedBox(width: 8),
                Row(
                  children: List.generate(
                    5,
                    (index) => Icon(
                      index < average.round()
                          ? Icons.star_rounded
                          : Icons.star_outline_rounded,
                      size: 19,
                      color: Theme.of(context).colorScheme.tertiary,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text('$total avis'),
              ],
            ),
            const SizedBox(height: 8),
            for (final review in reviews)
              Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Row(
                            children: List.generate(
                              5,
                              (index) => Icon(
                                index <
                                        (int.tryParse(
                                              review['rating']?.toString() ?? '',
                                            ) ??
                                            0)
                                    ? Icons.star_rounded
                                    : Icons.star_outline_rounded,
                                size: 16,
                                color: Theme.of(context).colorScheme.tertiary,
                              ),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            DateTime.tryParse(
                                      review['created_at']?.toString() ?? '',
                                    )
                                    ?.toLocal()
                                    .toString()
                                    .split('.')
                                    .first ??
                                '',
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                      if ((review['body']?.toString() ?? '').trim().isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(review['body'].toString()),
                      ],
                    ],
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Détail du produit'),
        actions: [
          IconButton(
            tooltip: 'Partager le produit',
            onPressed: _working
              ? null
              : () async {
                  try {
                    final data = await _future;
                    await _shareProduct(data.product);
                  } catch (_) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Lien de partage indisponible.'),
                      ),
                    );
                  }
                },
            icon: const Icon(Icons.share_outlined),
          ),
          IconButton(
            tooltip: 'Panier',
            onPressed: () => context.push('/cart'),
            icon: const Icon(Icons.shopping_cart_outlined),
          ),
        ],
      ),
      body: FutureBuilder<_ProductDetailsData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError || snapshot.data == null) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  snapshot.error?.toString() ??
                      'Impossible de charger cet article.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }

          final data = snapshot.data!;
          final product = data.product;
          final shop = product['shops'] is Map
              ? Map<String, dynamic>.from(product['shops'] as Map)
              : const <String, dynamic>{};
          final price = num.tryParse(product['price']?.toString() ?? '') ?? 0;
          final compareAt = num.tryParse(
            product['compare_at_price']?.toString() ?? '',
          );

          return ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              SizedBox(
                height: 360,
                child: data.images.isEmpty
                    ? const Center(child: Icon(Icons.image_outlined, size: 72))
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          PageView.builder(
                            itemCount: data.images.length,
                            onPageChanged: (index) =>
                                setState(() => _imageIndex = index),
                            itemBuilder: (_, index) => Image.network(
                              data.images[index],
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) =>
                                  const Center(child: Icon(Icons.broken_image_outlined)),
                            ),
                          ),
                          Positioned(
                            right: 14,
                            bottom: 14,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black54,
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Text(
                                  '${_imageIndex + 1}/${data.images.length}',
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 18, 16, 6),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(
                        '${price.toStringAsFixed(0)} XOF',
                        style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                              color: Theme.of(context).colorScheme.error,
                              fontWeight: FontWeight.w800,
                            ),
                      ),
                    ),
                    if (compareAt != null && compareAt > price)
                      Text(
                        '${compareAt.toStringAsFixed(0)} XOF',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              decoration: TextDecoration.lineThrough,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                child: Text(
                  product['name']?.toString() ?? 'Produit',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                child: Card(
                  child: ListTile(
                    leading: const Icon(Icons.storefront_outlined),
                    title: Text(shop['name']?.toString() ?? 'Boutique vérifiée'),
                    subtitle: const Text('Informations et produits de la boutique'),
                  ),
                ),
              ),
              if (data.groupBuys.isNotEmpty) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(
                    'Prix groupé',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                for (final group in data.groupBuys)
                  _GroupBuyOfferCard(
                    group: group,
                    onOrder: _working
                        ? null
                        : () => _orderAtGroupPrice(
                              group['group_buy_id'].toString(),
                            ),
                  ),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  'Description du produit',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Text(
                  product['description']?.toString().trim().isNotEmpty == true
                      ? product['description'].toString()
                      : 'Aucune description supplémentaire.',
                ),
              ),
              _reviewsSection(data.reviews),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton.icon(
                  onPressed: _working ? null : _addToCart,
                  icon: const Icon(Icons.add_shopping_cart_outlined),
                  label: Text(_working ? 'Traitement…' : 'Ajouter au panier'),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _GroupBuyOfferCard extends StatelessWidget {
  const _GroupBuyOfferCard({
    required this.group,
    required this.onOrder,
  });

  final Map<String, dynamic> group;
  final VoidCallback? onOrder;

  @override
  Widget build(BuildContext context) {
    final buyers = int.tryParse(group['paid_buyers']?.toString() ?? '') ?? 0;
    final minimum = int.tryParse(group['minimum_buyers']?.toString() ?? '') ?? 4;
    final price = num.tryParse(group['group_price']?.toString() ?? '') ?? 0;
    final completed = group['status']?.toString() == 'SUCCESS' || buyers >= minimum;
    final deadline = DateTime.tryParse(
      group['group_deadline_at']?.toString() ?? '',
    );
    final deadlineText = deadline == null
        ? 'Le délai de 48 h démarre au premier achat confirmé.'
        : 'Fin : ${deadline.toLocal()}';
    final activityRaw = group['activity'];
    final activity = activityRaw is List
        ? activityRaw
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList()
        : const <Map<String, dynamic>>[];

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.groups_outlined, color: Colors.green),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    group['title']?.toString() ?? 'Regroupement en cours',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                Chip(
                  label: Text(completed ? 'Réussi' : 'En cours'),
                ),
              ],
            ),
            Text(
              '${price.toStringAsFixed(0)} XOF',
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                    fontWeight: FontWeight.w800,
                  ),
            ),
            const SizedBox(height: 8),
            Text('Achats confirmés : $buyers / $minimum'),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: minimum == 0 ? 0 : (buyers / minimum).clamp(0, 1).toDouble(),
              minHeight: 7,
              borderRadius: BorderRadius.circular(8),
            ),
            const SizedBox(height: 8),
            Text(deadlineText, style: Theme.of(context).textTheme.bodySmall),
            if (activity.isNotEmpty) ...[
              const Divider(height: 18),
              const Text('Activité des acheteurs'),
              for (final item in activity.take(4))
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    radius: 15,
                    child: Icon(Icons.person_outline, size: 17),
                  ),
                  title: Text(item['label']?.toString() ?? 'Acheteur confirmé'),
                  subtitle: Text(item['paid_at']?.toString() ?? ''),
                  trailing: const Icon(
                    Icons.check_circle_outline,
                    color: Colors.green,
                    size: 18,
                  ),
                ),
            ],
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: onOrder,
                child: const Text('Commander au prix groupé'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProductDetailsData {
  const _ProductDetailsData({
    required this.product,
    required this.images,
    required this.groupBuys,
    required this.reviews,
  });

  final Map<String, dynamic> product;
  final List<String> images;
  final List<Map<String, dynamic>> groupBuys;
  final List<Map<String, dynamic>> reviews;
}
