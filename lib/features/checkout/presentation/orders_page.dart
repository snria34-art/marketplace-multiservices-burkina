import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import 'unpaid_countdown.dart';

/// Étapes affichées dans « Moi › Mes commandes ».
enum OrderBucket {
  pay('À payer', Icons.account_balance_wallet_outlined, {'PENDING_PAYMENT'}),
  group('Achat groupé', Icons.groups_2_outlined, <String>{}),
  preparing('En préparation', Icons.inventory_2_outlined,
      {'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP'}),
  receiving('À recevoir', Icons.local_shipping_outlined,
      {'IN_TRANSIT', 'PARTIALLY_FULFILLED'}),
  review('À évaluer', Icons.rate_review_outlined, {'DELIVERED'}),
  refund('Remboursements', Icons.currency_exchange,
      {'REFUNDED', 'DISPUTED'});

  const OrderBucket(this.label, this.icon, this.statuses);

  final String label;
  final IconData icon;
  final Set<String> statuses;

  static const mainRow = [pay, group, preparing, receiving, review];

  static OrderBucket? byName(String? name) {
    for (final bucket in values) {
      if (bucket.name == name) return bucket;
    }
    return null;
  }

  /// Étape d'une commande ; une commande terminée n'est plus « à évaluer ».
  static OrderBucket? of(Map<String, dynamic> order) {
    final status = order['status']?.toString().toUpperCase() ?? '';
    // Paiement à la livraison : tant que le livreur n'a rien encaissé, la
    // commande est « à payer ».
    if (order['awaiting_cash'] == true) return pay;
    for (final bucket in values) {
      if (bucket.statuses.contains(status)) {
        if (bucket == review && order['completed_at'] != null) return null;
        return bucket;
      }
    }
    return null;
  }
}

/// Libellé affiché pour une commande ; « en attente de paiement » tant que
/// l'argent n'est pas encaissé, y compris à la livraison.
String orderStatusLabel(Map<String, dynamic> order) {
  final raw = order['status']?.toString().toUpperCase() ?? '';
  if (order['completed_at'] != null) return 'Commande terminée';
  if (order['awaiting_cash'] == true) {
    return 'En attente de paiement · à payer à la livraison';
  }
  return _statusLabels[raw] ?? raw.replaceAll('_', ' ');
}

const _statusLabels = {
  'PENDING_PAYMENT': 'En attente de paiement',
  'PAID': 'Payée',
  'CONFIRMED': 'Confirmée',
  'PREPARING': 'En préparation',
  'READY_FOR_PICKUP': 'Prête pour enlèvement',
  'PARTIALLY_FULFILLED': 'Partiellement livrée',
  'IN_TRANSIT': 'En cours de livraison',
  'DELIVERED': 'Livrée',
  'CANCELLED': 'Annulée',
  'REFUNDED': 'Remboursée',
  'DISPUTED': 'Litige en cours',
};

/// Commandes du client, avec le drapeau « à payer à la livraison » posé.
///
/// La liste des commandes et le compteur de « Moi » passent tous deux par ici :
/// une commande est ainsi rangée dans la même étape aux deux endroits.
Future<List<Map<String, dynamic>>> loadCustomerOrders(WidgetRef ref) async {
  final repo = ref.read(checkoutRepositoryProvider);
  final client = ref.read(supabaseProvider);
  if (repo == null) return const [];
  final rows = await repo.orders(limit: 50);
  try {
    final r = await client?.rpc('my_cod_pending_orders');
    final ids = r is List ? r.map((e) => e.toString()).toSet() : <String>{};
    if (ids.isEmpty) return rows;
    return [
      for (final o in rows)
        ids.contains(o['order_id']?.toString()) ? {...o, 'awaiting_cash': true} : o,
    ];
  } catch (_) {
    return rows;
  }
}

enum _OrderFilter {
  all,
  payment,
  preparing,
  shipping,
  receive,
  review,
  disputes,
  completed,
}

const _orderFilters = <_OrderFilter>[
  _OrderFilter.all,
  _OrderFilter.payment,
  _OrderFilter.preparing,
  _OrderFilter.shipping,
  _OrderFilter.receive,
  _OrderFilter.review,
  _OrderFilter.disputes,
  _OrderFilter.completed,
];

class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key, this.bucket});

  /// Filtre facultatif (`/orders?etape=pay`).
  final OrderBucket? bucket;

  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  late Future<_OrdersPayload> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() => loadCustomerOrders(ref);

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(supabaseProvider);

    if (client?.auth.currentUser == null) {
      return const Scaffold(
        body: Center(
          child: Text('Connectez-vous pour voir vos commandes.'),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.bucket == null
            ? 'Mes commandes'
            : 'Mes commandes · ${widget.bucket!.label}'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Text(
                'Erreur des commandes : ${snapshot.error}',
              ),
            );
          }

          final all = snapshot.data ?? const <Map<String, dynamic>>[];
          final bucket = widget.bucket;
          final orders = bucket == null
              ? all
              : all.where((o) => OrderBucket.of(o) == bucket).toList();

            return _OrderCard(
              order: order,
              groups: groups,
              filter: filter,
              onConfirmReceived: onConfirmReceived,
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _future = _load());
              await _future;
            },
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.all(12),
                  sliver: SliverList.separated(
              itemCount: orders.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, index) {
                final order = orders[index];
                final rawStatus = order['status']?.toString() ?? '';
                final status = orderStatusLabel(order);
                final orderId = order['order_id']?.toString() ?? '';

                return Card(
                  child: ListTile(
                    leading: const CircleAvatar(
                      child: Icon(Icons.receipt_long_outlined),
                    ),
                    title: Text(order['order_ref']?.toString() ??
                        'Commande ${orderId.length > 8 ? orderId.substring(0, 8).toUpperCase() : orderId}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$status • ${order['created_at']?.toString() ?? ''}',
                        ),
                        if (rawStatus.toUpperCase() == 'PENDING_PAYMENT' &&
                            DateTime.tryParse(
                                    order['created_at']?.toString() ?? '') !=
                                null)
                          UnpaidCountdownChip(
                            createdAt: DateTime.parse(
                                    order['created_at'].toString())
                                .toLocal(),
                          ),
                      ],
                    ),
                    trailing: Text(
                      order['currency'] == null || order['currency'] == 'XOF'
                          ? fcfaText(order['total'])
                          : '${order['total']?.toString() ?? '0'} ${order['currency']}',
                    ),
                    onTap: orderId.isNotEmpty
                        ? () => context.push('/orders/$orderId')
                        : null,
                  ),
                );
              },
                  ),
                ),
                const RecommendedProductsSliver(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _RecommendedProductsSection extends ConsumerStatefulWidget {
  const _RecommendedProductsSection();

  @override
  ConsumerState<_RecommendedProductsSection> createState() =>
      _RecommendedProductsSectionState();
}

class _RecommendedProductsSectionState
    extends ConsumerState<_RecommendedProductsSection> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final catalog = ref.read(catalogRepositoryProvider);
    if (catalog == null) return const [];
    return catalog.products(limit: 8);
  }

  Future<void> _addToCart(Map<String, dynamic> product) async {
    final productId = product['id']?.toString() ?? '';
    if (productId.isEmpty) return;

    final client = ref.read(supabaseProvider);
    if (client?.auth.currentUser == null) {
      if (mounted) context.push('/auth');
      return;
    }

    final cart = ref.read(cartRepositoryProvider);
    if (cart == null) return;

    try {
      await cart.addToCart(productId: productId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Produit ajouté au panier.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Impossible d’ajouter ce produit : $error'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: Center(child: CircularProgressIndicator()),
          );
        }

        final products = snapshot.data ?? const <Map<String, dynamic>>[];
        if (snapshot.hasError || products.isEmpty) {
          return const SizedBox.shrink();
        }

        final catalog = ref.read(catalogRepositoryProvider);
        if (catalog == null) return const SizedBox.shrink();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Divider(height: 28),
            Text(
              'À découvrir',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 4),
            Text(
              'D’autres articles disponibles sur Marketplace Burkina',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, constraints) {
                final cardWidth = (constraints.maxWidth - 12) / 2;
                return Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: products.map((product) {
                    final rawImages = product['product_images'];
                    final firstImage = rawImages is List &&
                            rawImages.isNotEmpty &&
                            rawImages.first is Map
                        ? Map<String, dynamic>.from(rawImages.first as Map)
                        : const <String, dynamic>{};
                    final storagePath =
                        firstImage['storage_path']?.toString();

                    return SizedBox(
                      width: cardWidth,
                      child: _RecommendedProductCard(
                        product: product,
                        imageUrl: storagePath == null
                            ? Future.value(null)
                            : catalog.productImageUrl(storagePath),
                        onAdd: () => _addToCart(product),
                      ),
                    );
                  }).toList(),
                );
              },
            ),
          ],
        );
      },
    );
  }
}

class _RecommendedProductCard extends StatelessWidget {
  const _RecommendedProductCard({
    required this.product,
    required this.imageUrl,
    required this.onAdd,
  });

  final Map<String, dynamic> product;
  final Future<String?> imageUrl;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final rawShop = product['shops'];
    final shop = rawShop is Map
        ? Map<String, dynamic>.from(rawShop)
        : const <String, dynamic>{};

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 116,
            child: FutureBuilder<String?>(
              future: imageUrl,
              builder: (context, snapshot) {
                final url = snapshot.data;
                if (url == null || url.isEmpty) {
                  return const Center(
                    child: Icon(Icons.image_outlined, size: 42),
                  );
                }
                return Image.network(
                  url,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const Center(
                    child: Icon(Icons.image_not_supported_outlined, size: 42),
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 8, 9, 3),
            child: Text(
              product['name']?.toString() ?? 'Article',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Text(
              '${product['price']?.toString() ?? '0'} XOF',
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(7, 2, 5, 4),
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
                  tooltip: 'Ajouter au panier',
                  visualDensity: VisualDensity.compact,
                  onPressed: onAdd,
                  icon: const Icon(Icons.add_shopping_cart_outlined),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({
    required this.order,
    required this.groups,
    required this.filter,
    required this.onConfirmReceived,
  });

  final Map<String, dynamic> order;
  final List<Map<String, dynamic>> groups;
  final _OrderFilter filter;
  final Future<void> Function(String orderId) onConfirmReceived;

  @override
  Widget build(BuildContext context) {
    final orderId = order['order_id']?.toString() ?? '';
    final status = order['status']?.toString().toUpperCase() ?? '';
    final receiptConfirmed = order['completed_at'] != null;
    final reviewDeadline = DateTime.tryParse(
      order['review_deadline_at']?.toString() ?? '',
    );
    final reviewWindowOpen =
        reviewDeadline != null && reviewDeadline.isAfter(DateTime.now());
    final canConfirmReceipt = status == 'DELIVERED' &&
        !receiptConfirmed &&
        reviewWindowOpen;
    final cardStatus = status == 'CANCELLED' || status == 'REFUNDED'
        ? _statusLabel(status)
        : status == 'DELIVERED' && receiptConfirmed && reviewWindowOpen
            ? 'Réception confirmée'
            : status == 'DELIVERED' && !reviewWindowOpen
                ? 'Terminée'
                : _statusLabel(status);
    final canTrack = !const {'PENDING_PAYMENT', 'CANCELLED', 'REFUNDED'}
        .contains(status);
    final amount = order['total']?.toString() ?? '0';
    final currency = order['currency']?.toString().trim() ?? 'XOF';

    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.receipt_long_outlined, size: 22),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Commande #${_shortId(orderId)}',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        _formatDate(order['created_at']?.toString()),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text(
                      cardStatus,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ],
            ),
            if (groups.isNotEmpty) ...[
              const Divider(height: 22),
              ...groups.map((group) => _OrderGroupSummary(group: group)),
            ],
            const Divider(height: 22),
            Row(
              children: [
                const Expanded(
                  child: Text(
                    'Total payé / à payer',
                    style: TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  '$amount $currency',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: orderId.isEmpty
                      ? null
                      : () => context.push('/orders/$orderId'),
                  icon: Icon(
                    filter == _OrderFilter.review
                        ? Icons.star_outline
                        : Icons.receipt_long_outlined,
                  ),
                  label: Text(
                    filter == _OrderFilter.review ? 'Évaluer' : 'Détails',
                  ),
                ),
                if (canConfirmReceipt)
                  FilledButton.icon(
                    onPressed: orderId.isEmpty
                        ? null
                        : () => onConfirmReceived(orderId),
                    icon: const Icon(Icons.check_circle_outline),
                    label: const Text('Confirmer la réception'),
                  ),
                if (canTrack)
                  FilledButton.tonalIcon(
                    onPressed: orderId.isEmpty
                        ? null
                        : () => context.push('/delivery/$orderId'),
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: const Text('Suivre la livraison'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _OrderGroupSummary extends StatelessWidget {
  const _OrderGroupSummary({required this.group});

  final Map<String, dynamic> group;

  @override
  Widget build(BuildContext context) {
    final shop = group['shops'];
    final shopName = shop is Map
        ? (shop['name']?.toString() ?? 'Boutique')
        : 'Boutique';
    final rawItems = group['order_items'];
    final items = rawItems is List
        ? rawItems.whereType<Map>().toList()
        : const <Map>[];

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.storefront_outlined, size: 18),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  shopName,
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              Text(
                _statusLabel(group['status']?.toString().toUpperCase() ?? ''),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: 7),
          for (final item in items)
            Padding(
              padding: const EdgeInsets.only(left: 25, bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      item['product_name']?.toString() ?? 'Article',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text('×${item['quantity']?.toString() ?? '1'}'),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _OrdersPayload {
  const _OrdersPayload({
    required this.orders,
    required this.groupsByOrder,
  });

  const _OrdersPayload.empty()
      : orders = const [],
        groupsByOrder = const {};

  final List<Map<String, dynamic>> orders;
  final Map<String, List<Map<String, dynamic>>> groupsByOrder;
}

String _filterLabel(_OrderFilter filter) {
  switch (filter) {
    case _OrderFilter.all:
      return 'Toutes';
    case _OrderFilter.payment:
      return 'À payer';
    case _OrderFilter.preparing:
      return 'À préparer';
    case _OrderFilter.shipping:
      return 'En livraison';
    case _OrderFilter.receive:
      return 'À recevoir';
    case _OrderFilter.review:
      return 'À évaluer';
    case _OrderFilter.disputes:
      return 'Litiges';
    case _OrderFilter.completed:
      return 'Terminées';
  }
}

String _emptyMessage(_OrderFilter filter) {
  switch (filter) {
    case _OrderFilter.all:
      return 'Aucune commande pour le moment.';
    case _OrderFilter.payment:
      return 'Aucune commande en attente de paiement.';
    case _OrderFilter.preparing:
      return 'Aucune commande en préparation.';
    case _OrderFilter.shipping:
      return 'Aucune commande en cours de livraison.';
    case _OrderFilter.receive:
      return 'Aucune commande en attente de réception.';
    case _OrderFilter.review:
      return 'Aucune commande à évaluer pour le moment.';
    case _OrderFilter.disputes:
      return 'Aucune commande en litige.';
    case _OrderFilter.completed:
      return 'Aucune commande terminée.';
  }
}

String _statusLabel(String status) {
  switch (status) {
    case 'PENDING_PAYMENT':
      return 'Paiement en attente';
    case 'PAID':
      return 'Paiement confirmé';
    case 'CONFIRMED':
      return 'Confirmée';
    case 'PREPARING':
      return 'En préparation';
    case 'READY_FOR_PICKUP':
      return 'Prête à être remise';
    case 'PARTIALLY_FULFILLED':
      return 'Traitement partiel';
    case 'IN_TRANSIT':
      return 'En livraison';
    case 'DELIVERED':
      return 'Livrée';
    case 'CANCELLED':
      return 'Annulée';
    case 'REFUNDED':
      return 'Remboursée';
    case 'DISPUTED':
      return 'En litige';
    default:
      return status.isEmpty ? 'Statut inconnu' : status.replaceAll('_', ' ');
  }
}

String _shortId(String id) {
  if (id.isEmpty) return '-';
  return id.length <= 8 ? id.toUpperCase() : id.substring(0, 8).toUpperCase();
}

String _formatDate(String? raw) {
  final parsed = DateTime.tryParse(raw ?? '');
  if (parsed == null) return 'Date non disponible';
  final local = parsed.toLocal();
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$day/$month/${local.year} à $hour:$minute';
}
