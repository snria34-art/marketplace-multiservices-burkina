import '../../../core/format/date_text.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart' show SupabaseClient;

import '../../../core/providers/repository_providers.dart';
import '../../catalog/presentation/widgets/product_grid.dart';
import 'unpaid_countdown.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../../core/format/error_text.dart';

/// Étapes affichées dans « Moi › Mes commandes ».
enum OrderBucket {
  pay('À payer', Icons.account_balance_wallet_outlined, {'PENDING_PAYMENT'}),
  group('Achat groupé', Icons.groups_2_outlined, <String>{}),
  preparing('En préparation', Icons.inventory_2_outlined,
      {'PAID', 'CONFIRMED', 'PREPARING', 'READY_FOR_PICKUP'}),
  receiving('À recevoir', Icons.local_shipping_outlined,
      {'IN_TRANSIT', 'PARTIALLY_FULFILLED'}),
  review('À évaluer', Icons.rate_review_outlined, {'DELIVERED'}),
  refund('Retours et litiges', Icons.currency_exchange,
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
    // Retour ou litige ouvert par le client : « Retours et litiges ».
    if (order['has_claim'] == true) return refund;
    // Paiement à la livraison : « À payer » tant que la boutique n'a pas
    // accepté (le client peut encore devoir confirmer). Ensuite la commande
    // suit la préparation puis la livraison, comme une commande payée.
    if (order['awaiting_cash'] == true &&
        (status == 'PENDING_PAYMENT' || status == 'PAID')) {
      return pay;
    }
    for (final bucket in values) {
      if (bucket.statuses.contains(status)) {
        if (bucket == review && order['completed_at'] != null) return null;
        return bucket;
      }
    }
    return null;
  }
}

/// Marque « à payer à la livraison » les commandes renvoyées par
/// `my_cod_pending_orders`. Utilisé par la liste « Mes commandes » ET par les
/// compteurs de l'écran Moi, pour qu'ils rangent les commandes de la même façon.
List<Map<String, dynamic>> markAwaitingCash(
  List<Map<String, dynamic>> rows,
  Object? codPendingIds,
) {
  final ids = codPendingIds is List
      ? codPendingIds.map((e) => e.toString()).toSet()
      : <String>{};
  if (ids.isEmpty) return rows;
  return [
    for (final o in rows)
      ids.contains(o['order_id']?.toString()) ? {...o, 'awaiting_cash': true} : o,
  ];
}

/// Marque les commandes qui ont un retour, un litige ou un remboursement
/// demandé par le client (le statut de la commande, lui, ne change pas).
List<Map<String, dynamic>> markClaims(
  List<Map<String, dynamic>> rows,
  Set<String> claimOrderIds,
) {
  if (claimOrderIds.isEmpty) return rows;
  return [
    for (final o in rows)
      claimOrderIds.contains(o['order_id']?.toString()) ? {...o, 'has_claim': true} : o,
  ];
}

/// Photos affichées sur chaque commande : une par article (copie prise à la
/// commande, sinon la première photo du produit), 3 au plus, et le nombre
/// total d'articles pour afficher « +2 ».
Map<String, ({List<String> paths, int items})> pickOrderThumbs(
  List groups,
  List productImages,
) {
  final byProduct = <String, String>{};
  for (final img in productImages) {
    if (img is! Map) continue;
    final id = img['product_id']?.toString();
    final path = img['storage_path']?.toString() ?? '';
    if (id != null && path.isNotEmpty) byProduct.putIfAbsent(id, () => path);
  }
  final paths = <String, List<String>>{};
  final counts = <String, int>{};
  for (final g in groups) {
    if (g is! Map) continue;
    final orderId = g['order_id']?.toString();
    final items = g['order_items'];
    if (orderId == null || items is! List) continue;
    for (final it in items) {
      if (it is! Map) continue;
      counts[orderId] = (counts[orderId] ?? 0) + 1;
      final own = it['product_image_path']?.toString() ?? '';
      final path = own.isNotEmpty ? own : byProduct[it['product_id']?.toString()];
      final list = paths.putIfAbsent(orderId, () => []);
      if (path != null && path.isNotEmpty && list.length < 3) list.add(path);
    }
  }
  return {
    for (final e in counts.entries)
      if ((paths[e.key] ?? const []).isNotEmpty)
        e.key: (paths: paths[e.key]!, items: e.value),
  };
}

/// Ajoute « thumb_paths » et « item_count » aux commandes. Facultatif : sans photo, l'icône reste.
Future<List<Map<String, dynamic>>> attachOrderThumbs(
  SupabaseClient? client,
  List<Map<String, dynamic>> rows,
) async {
  final ids = [
    for (final o in rows)
      if ((o['order_id']?.toString() ?? '').isNotEmpty) o['order_id'].toString(),
  ];
  if (client == null || ids.isEmpty) return rows;
  try {
    final groups = <dynamic>[];
    for (var i = 0; i < ids.length; i += 100) {
      groups.addAll(await client
          .from('order_groups')
          .select('order_id,order_items(product_id,product_image_path)')
          .inFilter('order_id', ids.sublist(i, i + 100 > ids.length ? ids.length : i + 100)));
    }
    final missing = <String>{
      for (final g in groups)
        if (g is Map && g['order_items'] is List)
          for (final it in g['order_items'] as List)
            if (it is Map &&
                (it['product_image_path']?.toString() ?? '').isEmpty &&
                it['product_id'] != null)
              it['product_id'].toString(),
    }.toList();
    final images = <dynamic>[];
    for (var i = 0; i < missing.length; i += 100) {
      images.addAll(await client
          .from('product_images')
          .select('product_id,storage_path,sort_order')
          .inFilter('product_id', missing.sublist(i, i + 100 > missing.length ? missing.length : i + 100))
          .order('sort_order'));
    }
    final thumbs = pickOrderThumbs(groups, images);
    return [
      for (final o in rows)
        thumbs[o['order_id']?.toString()] == null
            ? o
            : {
                ...o,
                'thumb_paths': thumbs[o['order_id'].toString()]!.paths,
                'item_count': thumbs[o['order_id'].toString()]!.items,
              },
    ];
  } catch (_) {
    return rows;
  }
}

/// Commandes du client qui ont un retour ou un litige (lecture permise par
/// les règles de la base au client concerné).
Future<Set<String>> loadClaimOrderIds(SupabaseClient? client) async {
  if (client == null) return {};
  final ids = <String>{};
  for (final table in const ['returns', 'disputes']) {
    try {
      final rows = await client.from(table).select('order_id').limit(200);
      for (final r in rows) {
        final id = r['order_id']?.toString();
        if (id != null) ids.add(id);
      }
    } catch (_) {
      // Facultatif : la liste reste utilisable sans ce repère.
    }
  }
  return ids;
}

/// Libellé affiché pour une commande. À payer à la livraison : l'étape
/// (préparation, livraison…) suivie de « à payer à la livraison ».
String orderStatusLabel(Map<String, dynamic> order) {
  final raw = order['status']?.toString().toUpperCase() ?? '';
  if (order['completed_at'] != null) return 'Commande terminée';
  if (order['awaiting_cash'] == true) {
    if (raw == 'PENDING_PAYMENT' || raw == 'PAID') {
      return 'À payer à la livraison';
    }
    final stage = _statusLabels[raw];
    return stage == null ? 'À payer à la livraison' : '$stage · à payer à la livraison';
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

class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key, this.bucket});

  /// Filtre facultatif (`/orders?etape=pay`).
  final OrderBucket? bucket;

  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  late Future<List<Map<String, dynamic>>> _future;

  /// Nombre de commandes chargées ; « Voir plus » en ajoute 50.
  static const _pageSize = 50;
  int _limit = _pageSize;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) return const [];
    final client = ref.read(supabaseProvider);
    var rows = markClaims(await repo.orders(limit: _limit), await loadClaimOrderIds(client));
    rows = await attachOrderThumbs(client, rows);
    try {
      final r = await client?.rpc('my_cod_pending_orders');
      return markAwaitingCash(rows, r);
    } catch (_) {
      return rows;
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = ref.watch(supabaseProvider);

    if (client?.auth.currentUser == null) {
      return const SignInRequiredScaffold(
        title: 'Mes commandes',
        message: 'Connectez-vous pour voir vos commandes.',
      );
    }

    return Scaffold(
      appBar: AppBar(
        leading: const AppBackButton(),
        title: Text(widget.bucket == null
            ? 'Mes commandes'
            : 'Mes commandes · ${widget.bucket!.label}'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Text(
                friendlyError(snapshot.error),
              ),
            );
          }

          final all = snapshot.data ?? const <Map<String, dynamic>>[];
          // Toutes les commandes ne sont pas encore chargées.
          final hasMore = all.length >= _limit;
          final loadingMore =
              snapshot.connectionState == ConnectionState.waiting;
          final bucket = widget.bucket;
          final orders = bucket == null
              ? all
              : all.where((o) => OrderBucket.of(o) == bucket).toList();

          if (orders.isEmpty) {
            return const Center(
              child: Text('Aucune commande pour le moment.'),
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
                final thumbPaths = [
                  for (final p in (order['thumb_paths'] as List? ?? const [])) p.toString(),
                ];
                final itemCount = (order['item_count'] as num?)?.toInt() ?? thumbPaths.length;

                return Card(
                  child: ListTile(
                    leading: thumbPaths.length > 1
                        ? null
                        : _OrderThumb(path: thumbPaths.isEmpty ? null : thumbPaths.first),
                    title: Text(order['order_ref']?.toString() ??
                        'Commande ${orderId.length > 8 ? orderId.substring(0, 8).toUpperCase() : orderId}'),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '$status • ${frDateTime(order['created_at'])}',
                        ),
                        if (thumbPaths.length > 1)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: _OrderThumbStrip(
                              paths: thumbPaths,
                              more: itemCount - thumbPaths.length,
                            ),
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
                      fcfaText(order['total']),
                    ),
                    onTap: orderId.isNotEmpty
                        ? () => context.push('/orders/$orderId')
                        : null,
                  ),
                );
              },
                  ),
                ),
                if (hasMore)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                      child: OutlinedButton(
                        onPressed: loadingMore
                            ? null
                            : () => setState(() {
                                  _limit += _pageSize;
                                  _future = _load();
                                }),
                        child: Text(loadingMore
                            ? 'Chargement…'
                            : 'Voir les commandes plus anciennes'),
                      ),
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

/// Photo du premier article de la commande, ou l'icône de commande.
class _OrderThumb extends ConsumerWidget {
  const _OrderThumb({required this.path, this.size = 52});

  final String? path;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const fallback = CircleAvatar(child: Icon(Icons.receipt_long_outlined));
    final p = path?.trim() ?? '';
    final catalog = ref.watch(catalogRepositoryProvider);
    if (p.isEmpty || catalog == null) return fallback;
    return FutureBuilder<String?>(
      future: catalog.productImageUrl(p),
      builder: (context, snap) {
        final url = snap.data;
        if (url == null) return fallback;
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            cacheWidth: (size * 3).round(),
            semanticLabel: 'Photo de l’article commandé',
            errorBuilder: (_, _, _) => fallback,
          ),
        );
      },
    );
  }
}

/// Jusqu'à 3 photos d'articles côte à côte, puis « +2 » s'il y en a plus.
class _OrderThumbStrip extends StatelessWidget {
  const _OrderThumbStrip({required this.paths, required this.more});

  final List<String> paths;
  final int more;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final p in paths)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _OrderThumb(path: p, size: 48),
          ),
        if (more > 0)
          Container(
            width: 48,
            height: 48,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: const Color(0xFFF1F1F1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              '+$more',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
      ],
    );
  }
}
