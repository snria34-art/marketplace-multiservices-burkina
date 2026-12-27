import '../../../core/orders/order_receipt_dialog.dart';
import '../../../core/orders/order_refs.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import 'widgets/order_group_actions.dart';
import 'widgets/ready_packages_card.dart';
import 'widgets/returned_packages_card.dart';
import '../../cart/domain/cart_line.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/weight_text.dart';
import '../../../core/widgets/app_back_button.dart';

/// Règle affichée au vendeur pour une commande à payer à la livraison.
String? sellerCodLine(Map<String, dynamic> group) {
  final c = group['cod_confirmed'];
  if (c is! bool) return null;
  return c
      ? 'À payer à la livraison · confirmée par le client'
      : 'À payer à la livraison · en attente de confirmation du client : ne pas expédier';
}

/// État affiché au fournisseur. Une commande à payer à la livraison passe en
/// « PAID » pour être préparée, mais l'argent n'est pas encore encaissé.
String sellerStatusLabel(Map<String, dynamic> group, Map<String, String> labels) {
  final status = group['status']?.toString();
  if (status == 'PAID' && group['cod_confirmed'] is bool) {
    return 'À encaisser à la livraison';
  }
  return labels[status] ?? status ?? '-';
}

class SellerOrdersPage extends ConsumerStatefulWidget {
  const SellerOrdersPage({super.key});

  @override
  ConsumerState<SellerOrdersPage> createState() => _SellerOrdersPageState();
}

class _SellerOrdersPageState extends ConsumerState<SellerOrdersPage> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;

    if (client == null || user == null) return const [];

    final sellerRows = await client
        .from('sellers')
        .select('id')
        .eq('user_id', user.id)
        .limit(1);

    if ((sellerRows as List).isEmpty) return const [];

    final sellerId = (sellerRows.first as Map)['id'].toString();

    final shopRows = await client
        .from('shops')
        .select('id,name')
        .eq('seller_id', sellerId);

    final shopIds = (shopRows as List)
        .map((row) => (row as Map)['id']?.toString())
        .whereType<String>()
        .toList();

    if (shopIds.isEmpty) return const [];

    final groups = await client
        .from('order_groups')
        .select(
          'id,order_id,shop_id,status,subtotal,created_at,shops(name),order_items(product_name,quantity,unit_price,total_price,weight_grams,restaurant_customizations,kitchen_note)',
        )
        .inFilter('shop_id', shopIds)
        .order('created_at', ascending: false)
        .limit(200);

    final rows = (groups as List)
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    await attachOrderRefs(client, rows);

    // État d'achat groupé de mes commandes (sans identité des acheteurs).
    try {
      final states = await client.rpc('seller_group_buy_order_states');
      if (states is List) {
        final byOrder = <String, Map<String, dynamic>>{};
        for (final raw in states.whereType<Map>()) {
          byOrder[raw['order_id'].toString()] = Map<String, dynamic>.from(raw);
        }
        for (final row in rows) {
          final state = byOrder[row['order_id']?.toString()];
          if (state != null) row['group_buy'] = state;
        }
      }
    } catch (_) {
      // Information complémentaire : la liste reste utilisable sans elle.
    }
    // Commandes à payer à la livraison : confirmées ou non par le client.
    try {
      final cod = await client.rpc('seller_cod_order_states');
      if (cod is List) {
        final byOrder = <String, bool>{
          for (final raw in cod.whereType<Map>())
            raw['order_id'].toString(): raw['confirmed'] == true,
        };
        for (final row in rows) {
          final c = byOrder[row['order_id']?.toString()];
          if (c != null) row['cod_confirmed'] = c;
        }
      }
    } catch (_) {
      // Information complémentaire : la liste reste utilisable sans elle.
    }
    return rows;
  }

  static const _statusLabels = {
    'PENDING_PAYMENT': 'En attente de paiement',
    'PAID': 'Payée',
    'CONFIRMED': 'Confirmée',
    'PREPARING': 'En préparation',
    'READY_FOR_PICKUP': 'Prête pour le livreur',
    'PARTIALLY_FULFILLED': 'Partiellement traitée',
    'IN_TRANSIT': 'En livraison',
    'DELIVERED': 'Livrée',
    'CANCELLED': 'Annulée',
    'REFUNDED': 'Remboursée',
    'DISPUTED': 'En litige',
  };

  static String? _groupBuyLine(Map<String, dynamic> group) {
    final g = group['group_buy'];
    if (g is! Map) return null;
    switch (g['group_status']) {
      case 'SUCCESS':
        return 'Achat groupé complet : à préparer';
      case 'OPEN':
        return 'Achat groupé en cours (${g['paid_count']}/${g['target']} payés) : '
            'ne pas préparer avant qu’il soit complet';
      case 'FAILED':
        return 'Achat groupé non complété : ne pas expédier (remboursement)';
      default:
        return 'Achat groupé : ne pas préparer';
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = ref.watch(supabaseProvider)?.auth.currentUser != null;

    if (!signedIn) {
      return const SignInRequiredScaffold(
        title: 'Commandes reçues',
        message: 'Connectez-vous à votre compte vendeur.',
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Commandes vendeur'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.cloud_off_outlined, size: 40),
                    const SizedBox(height: 12),
                    const Text(
                      'Impossible de charger les commandes. Vérifiez votre connexion puis réessayez.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
                    FilledButton.icon(
                      onPressed: () => setState(() => _future = _load()),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ),
              ),
            );
          }

          final groups =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (groups.isEmpty) {
            return const Center(
              child: Text('Aucune commande pour vos boutiques.'),
            );
          }

          return RefreshIndicator(
            onRefresh: () async {
              setState(() => _future = _load());
              await _future;
            },
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: groups.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (_, rawIndex) {
                if (rawIndex == 0) {
                  return const Column(
                    children: [ReturnedPackagesCard(), ReadyPackagesCard()],
                  );
                }
                final index = rawIndex - 1;
                final group = groups[index];
                final shop = group['shops'] is Map
                    ? Map<String, dynamic>.from(group['shops'] as Map)
                    : const <String, dynamic>{};
                final rawItems = group['order_items'];
                final items = rawItems is List ? rawItems : const [];

                return Card(
                  child: ExpansionTile(
                    title: Text(
                      shop['name']?.toString() ?? 'Boutique',
                    ),
                    subtitle: Text(
                      '${group['requested_delivery_at'] != null
                              ? '⏰ À livrer ${formatRequestedDelivery(
                                      group['requested_delivery_at'])}\n'
                              : ''}Commande : ${group['order_ref']?.toString() ??
                              group['order_id']?.toString() ??
                              '-'}\nÉtat : ${sellerStatusLabel(group, _statusLabels)} • Sous-total : ${fcfaText(group['subtotal'])}${_groupBuyLine(group) == null
                              ? ''
                              : '\n${_groupBuyLine(group)!}'}${sellerCodLine(group) == null
                              ? ''
                              : '\n${sellerCodLine(group)!}'}',
                    ),
                    initiallyExpanded: const {'PAID', 'CONFIRMED', 'PREPARING'}
                        .contains(group['status']),
                    children: [
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton.icon(
                          onPressed: () => showOrderReceipt(
                              context, ref, group['order_id'].toString()),
                          icon: const Icon(Icons.receipt_long_outlined, size: 18),
                          label: const Text('Reçu'),
                        ),
                      ),
                      for (final rawItem in items)
                        Builder(
                          builder: (context) {
                            final item =
                                Map<String, dynamic>.from(rawItem as Map);

                            return ListTile(
                              title: Text(
                                item['product_name']?.toString() ??
                                    'Produit',
                              ),
                              subtitle: Text(
                                'Qté : ${lineQuantityLabel(item['quantity'], item['weight_grams'])} • ${fcfaText(item['unit_price'])}'
                                '${orderItemDetails(item).isEmpty ? '' : '\n${orderItemDetails(item)}'}',
                              ),
                              trailing: Text(
                                fcfaText(item['total_price']),
                              ),
                            );
                          },
                        ),
                      OrderGroupActions(
                        orderGroupId: group['id'].toString(),
                        status: group['status']?.toString() ?? '',
                        groupBuyStatus: group['group_buy'] is Map
                            ? (group['group_buy'] as Map)['group_status']?.toString()
                            : null,
                        onChanged: () => setState(() => _future = _load()),
                      ),
                    ],
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
