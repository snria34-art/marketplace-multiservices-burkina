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

class OrdersPage extends ConsumerStatefulWidget {
  const OrdersPage({super.key, this.bucket});

  /// Filtre facultatif (`/orders?etape=pay`).
  final OrderBucket? bucket;

  @override
  ConsumerState<OrdersPage> createState() => _OrdersPageState();
}

class _OrdersPageState extends ConsumerState<OrdersPage> {
  late Future<List<Map<String, dynamic>>> _future;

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
