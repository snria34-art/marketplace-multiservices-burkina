import 'widgets/stock_adjust_sheet.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'widgets/order_group_actions.dart';
import 'widgets/ready_packages_card.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import 'seller_staff_page.dart' show staffRoleLabels;
import '../../../core/theme/app_colors.dart';
import '../../../core/format/weight_text.dart';
import '../../../core/widgets/app_back_button.dart';
import '../../../core/format/address_text.dart';
import 'seller_orders_page.dart' show sellerCodLine;
import '../../../core/format/status_text.dart';

const _orderStatusLabels = {
  'PENDING_PAYMENT': 'En attente de paiement',
  'PAID': 'Nouvelle · à accepter',
  'CONFIRMED': 'Confirmée',
  'PREPARING': 'En préparation',
  'READY_FOR_PICKUP': 'Prête à enlever',
  'PARTIALLY_FULFILLED': 'Partiellement livrée',
  'IN_TRANSIT': 'En livraison',
  'DELIVERED': 'Livrée',
  'CANCELLED': 'Annulée',
  'REFUNDED': 'Remboursée',
  'DISPUTED': 'Litige',
};

/// Ligne d'article vue par l'agent, avec les choix du client et la note
/// pour la cuisine (comme sur l'écran du propriétaire).
String agentItemLine(Map<String, dynamic> it) {
  final lines = [receiptLineLabel(it['quantity'], it['name'], it['weight_grams'])];
  final choices = it['choices']?.toString().trim();
  if (choices != null && choices.isNotEmpty) lines.add('   🍽️ $choices');
  final note = it['note']?.toString().trim();
  if (note != null && note.isNotEmpty) lines.add('   📝 $note');
  return lines.join('\n');
}

String _agentError(Object error) {
  final text = error is PostgrestException ? error.message : error.toString();
  if (text.contains('agent_day_not_open')) {
    return 'Votre journée n’est pas ouverte. Fermez puis rouvrez l’App et '
        'saisissez votre code.';
  }
  if (text.contains('agent_required')) return 'Vous n’êtes agent d’aucun fournisseur.';
  if (text.contains('forbidden')) return 'Votre rôle ne donne pas accès à cette partie.';
  return 'Chargement impossible. Vérifiez votre connexion.';
}

String _xof(Object? raw) {
  final v = raw is num ? raw : num.tryParse(raw?.toString() ?? '');
  if (v == null) return '';
  final d = v.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < d.length; i++) {
    if (i > 0 && (d.length - i) % 3 == 0) b.write(' ');
    b.write(d[i]);
  }
  return '$b FCFA';
}

/// Espace agent : commandes et stock du fournisseur, selon le rôle.
class AgentPage extends ConsumerStatefulWidget {
  const AgentPage({super.key});

  @override
  ConsumerState<AgentPage> createState() => _AgentPageState();
}

class _AgentPageState extends ConsumerState<AgentPage> {
  late Future<Map<String, dynamic>?> _context = _loadContext();
  late Future<List<Map<String, dynamic>>> _orders = _loadOrders();
  late Future<List<Map<String, dynamic>>> _stock = _loadList('agent_stock');

  Future<Map<String, dynamic>?> _loadContext() async {
    final raw = await ref.read(supabaseProvider)?.rpc('agent_context');
    return raw is Map ? Map<String, dynamic>.from(raw) : null;
  }

  Future<List<Map<String, dynamic>>> _loadList(String rpc) async {
    final raw = await ref.read(supabaseProvider)?.rpc(rpc);
    return (raw is List ? raw : const [])
        .map((r) => Map<String, dynamic>.from(r as Map))
        .toList();
  }

  /// Commandes + repère « paiement à la livraison confirmé ou non par le
  /// client » (même règle que l'écran du propriétaire : ne pas expédier).
  Future<List<Map<String, dynamic>>> _loadOrders() async {
    final rows = await _loadList('agent_orders');
    try {
      final cod = await ref.read(supabaseProvider)?.rpc('seller_cod_order_states');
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

  void _reload() => setState(() {
        _context = _loadContext();
        _orders = _loadOrders();
        _stock = _loadList('agent_stock');
      });

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _context,
      builder: (context, snapshot) {
        final ctx = snapshot.data;
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            appBar: AppBar(leading: const AppBackButton(), title: const Text('Espace agent')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        if (ctx == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Espace agent')),
            body: const Center(child: Text('Vous n’êtes agent d’aucun fournisseur.')),
          );
        }
        final showStock = ctx['can_see_stock'] == true;
        final role = staffRoleLabels[ctx['role']] ?? ctx['role'];

        return DefaultTabController(
          length: showStock ? 2 : 1,
          child: Scaffold(
            appBar: AppBar(
              title: Text('${ctx['seller_name']}'),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(76),
                child: Column(
                  children: [
                    Text('Vous êtes : $role',
                        style: const TextStyle(color: Color(0xFF555555))),
                    TabBar(tabs: [
                      const Tab(text: 'Commandes'),
                      if (showStock) const Tab(text: 'Stock'),
                    ]),
                  ],
                ),
              ),
              actions: [
                if (const ['MANAGER', 'VENDEUR'].contains(ctx['role']))
                  IconButton(
                    tooltip: 'Messages des clients',
                    onPressed: () => context.push('/discussions'),
                    icon: const Icon(Icons.forum_outlined),
                  ),
                if (const ['MANAGER', 'VENDEUR', 'CAISSIER'].contains(ctx['role']))
                  IconButton(
                    tooltip: 'Caisse',
                    onPressed: () => context.push('/caisse'),
                    icon: const Icon(Icons.point_of_sale),
                  ),
                IconButton(
                  tooltip: 'Actualiser',
                  onPressed: _reload,
                  icon: const Icon(Icons.refresh),
                ),
                IconButton(
                  tooltip: 'Terminer ma journée',
                  icon: const Icon(Icons.logout),
                  onPressed: () async {
                    await ref.read(personalCodeRepositoryProvider)?.endMyWorkDay();
                    personalCodeRelock.value++;
                  },
                ),
              ],
            ),
            body: TabBarView(
              children: [
                _OrdersTab(future: _orders, onRefresh: _reload),
                if (showStock) _StockTab(future: _stock, onRefresh: _reload),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _OrdersTab extends StatelessWidget {
  const _OrdersTab({required this.future, required this.onRefresh});

  final Future<List<Map<String, dynamic>>> future;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_agentError(snapshot.error!), textAlign: TextAlign.center),
            ),
          );
        }
        final orders = snapshot.data ?? const [];
        if (orders.isEmpty) {
          return const Center(child: Text('Aucune commande pour vous en ce moment.'));
        }
        return RefreshIndicator(
          onRefresh: () async => onRefresh(),
          child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: orders.length + 1,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, rawIndex) {
              if (rawIndex == 0) return const ReadyPackagesCard();
              final o = orders[rawIndex - 1];
              final items = (o['items'] is List ? o['items'] as List : const [])
                  .whereType<Map>()
                  .map((it) => agentItemLine(Map<String, dynamic>.from(it)))
                  .join('\n');
              final address = o['delivery_address'];
              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Commande ${o['order_ref']}',
                              style: const TextStyle(
                                  fontSize: 16, fontWeight: FontWeight.w700),
                            ),
                          ),
                          Text(
                            _orderStatusLabels[o['status']] ?? '${o['status']}',
                            style: const TextStyle(color: AppColors.red),
                          ),
                        ],
                      ),
                      if (o['group_buy_status'] != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          o['group_buy_status'] == 'SUCCESS'
                              ? 'Achat groupé complet : à préparer'
                              : o['group_buy_status'] == 'OPEN'
                                  ? 'Achat groupé en cours : ne pas préparer'
                                  : 'Achat groupé non complété : ne pas expédier',
                          style: TextStyle(
                            fontSize: 12,
                            color: o['group_buy_status'] == 'SUCCESS'
                                ? AppColors.green
                                : AppColors.warning,
                          ),
                        ),
                      ],
                      if (sellerCodLine(o) != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          sellerCodLine(o)!,
                          style: TextStyle(
                            fontSize: 12,
                            color: o['cod_confirmed'] == true ? AppColors.green : AppColors.warning,
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(items.isEmpty ? '—' : items),
                      if (o['subtotal'] != null) ...[
                        const SizedBox(height: 6),
                        Text(_xof(o['subtotal']),
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                      ],
                      OrderGroupActions(
                        orderGroupId: '${o['id']}',
                        status: '${o['status']}',
                        groupBuyStatus: o['group_buy_status']?.toString(),
                        onChanged: onRefresh,
                      ),
                      if (address is Map) ...[
                        const SizedBox(height: 6),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Icon(Icons.place_outlined, size: 18),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(deliveryAddressText(address)),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _StockTab extends StatelessWidget {
  const _StockTab({required this.future, required this.onRefresh});

  final Future<List<Map<String, dynamic>>> future;
  final VoidCallback onRefresh;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text(_agentError(snapshot.error!), textAlign: TextAlign.center),
            ),
          );
        }
        final products = snapshot.data ?? const [];
        if (products.isEmpty) return const Center(child: Text('Aucun produit.'));
        return RefreshIndicator(
          onRefresh: () async => onRefresh(),
          child: ListView.separated(
            itemCount: products.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, i) {
              final p = products[i];
              final available = (p['available'] as num?)?.toInt() ?? 0;
              final threshold = (p['threshold'] as num?)?.toInt() ?? 5;
              final low = threshold > 0 && available <= threshold;
              final variants = (p['variants'] is List ? p['variants'] as List : const [])
                  .whereType<Map>()
                  .map((v) => Map<String, dynamic>.from(v))
                  .toList();
              return ListTile(
                onTap: p['can_edit'] == true
                    ? () async {
                        final changed = await showStockAdjustSheet(
                          context,
                          productId: '${p['id']}',
                          productName: p['name']?.toString() ?? 'Produit',
                          variants: variants,
                          threshold: threshold,
                        );
                        if (changed) onRefresh();
                      }
                    : null,
                title: Text(p['name']?.toString() ?? 'Produit'),
                subtitle: Text('${p['shop_name']} · réservé ${p['reserved']}'
                    '${variants.isEmpty ? '' : ' · ${countText(variants.length, 'conditionnement(s)')}'}'
                    '${p['can_edit'] == true ? ' · toucher pour modifier' : ''}'),
                trailing: Text(
                  '$available dispo',
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: low ? AppColors.danger : AppColors.green,
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}
