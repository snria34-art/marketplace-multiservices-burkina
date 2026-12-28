import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/format/status_text.dart';
import '../../../core/theme/app_colors.dart';

/// Statistiques : ventes, commandes, nouveaux clients et commissions par jour.
class AdminStatsPage extends ConsumerStatefulWidget {
  const AdminStatsPage({super.key});

  @override
  ConsumerState<AdminStatsPage> createState() => _AdminStatsPageState();
}

class _AdminStatsPageState extends ConsumerState<AdminStatsPage> {
  int _days = 30;
  String _metric = 'sales';
  late Future<Map<String, dynamic>> _future = _load();

  static const _metrics = {
    'sales': 'Ventes (FCFA)',
    'orders': 'Commandes payées',
    'new_customers': 'Nouveaux clients',
    'commissions': 'Commissions (FCFA)',
    'cancelled': 'Annulations',
  };

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final d = await client.rpc('admin_daily_stats', params: {'p_days': _days});
    return d is Map ? Map<String, dynamic>.from(d) : const {};
  }

  String _n(num v) {
    final s = v.round().toString();
    final b = StringBuffer();
    for (var i = 0; i < s.length; i++) {
      if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
      b.write(s[i]);
    }
    return b.toString();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Statistiques')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Chargement impossible. Toucher pour réessayer'),
              ),
            );
          }
          final data = snap.data ?? const {};
          final days = (data['days'] as List? ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          final totals = data['totals'] is Map
              ? Map<String, dynamic>.from(data['totals'] as Map)
              : const <String, dynamic>{};
          final top = (data['top_products'] as List? ?? const []).whereType<Map>().toList();
          num sum(String k) => days.fold<num>(0, (a, d) => a + (num.tryParse('${d[k]}') ?? 0));
          final values = [for (final d in days) num.tryParse('${d[_metric]}') ?? 0];
          final maxV = values.fold<num>(0, (a, b) => a > b ? a : b);

          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 7, label: Text('7 j')),
                    ButtonSegment(value: 30, label: Text('30 j')),
                    ButtonSegment(value: 90, label: Text('90 j')),
                  ],
                  selected: {_days},
                  onSelectionChanged: (v) => setState(() {
                    _days = v.first;
                    _future = _load();
                  }),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Tile('Ventes', '${_n(sum('sales'))} F'),
                    _Tile('Commandes', _n(sum('orders'))),
                    _Tile('Nouveaux clients', _n(sum('new_customers'))),
                    _Tile('Commissions', '${_n(sum('commissions'))} F'),
                  ],
                ),
                const SizedBox(height: 16),
                DropdownButton<String>(
                  value: _metric,
                  isExpanded: true,
                  items: [
                    for (final m in _metrics.entries)
                      DropdownMenuItem(value: m.key, child: Text(m.value)),
                  ],
                  onChanged: (v) => setState(() => _metric = v ?? 'sales'),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 180,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (var i = 0; i < values.length; i++)
                        Expanded(
                          child: Tooltip(
                            message: '${frDate(days[i]['day'])} : ${_n(values[i])}',
                            child: Container(
                              margin: const EdgeInsets.symmetric(horizontal: 1),
                              height: maxV == 0 ? 2 : 2 + 170 * values[i] / maxV,
                              decoration: BoxDecoration(
                                color: AppColors.green,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                if (days.isNotEmpty)
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(frDate(days.first['day']), style: const TextStyle(fontSize: 11)),
                      Text(frDate(days.last['day']), style: const TextStyle(fontSize: 11)),
                    ],
                  ),
                const SizedBox(height: 16),
                const Text('À traiter', style: TextStyle(fontWeight: FontWeight.w700)),
                Card(
                  child: Column(
                    children: [
                      ListTile(dense: true, title: const Text('Commandes à expédier'),
                          trailing: Text('${totals['orders_to_ship'] ?? 0}')),
                      ListTile(dense: true, title: const Text('Remboursements demandés'),
                          trailing: Text('${totals['open_refunds'] ?? 0}')),
                      ListTile(dense: true, title: const Text('Boutiques en attente de validation'),
                          trailing: Text('${totals['pending_sellers'] ?? 0}')),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                const Text('Plateforme', style: TextStyle(fontWeight: FontWeight.w700)),
                Card(
                  child: Column(
                    children: [
                      ListTile(dense: true, title: const Text('Clients inscrits'),
                          trailing: Text('${totals['customers'] ?? 0}')),
                      ListTile(dense: true, title: const Text('Boutiques actives'),
                          trailing: Text('${totals['active_shops'] ?? 0}')),
                      ListTile(dense: true, title: const Text('Produits en ligne'),
                          trailing: Text('${totals['active_products'] ?? 0}')),
                    ],
                  ),
                ),
                if (top.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Meilleures ventes', style: TextStyle(fontWeight: FontWeight.w700)),
                  Card(
                    child: Column(
                      children: [
                        for (final p in top)
                          ListTile(
                            dense: true,
                            title: Text('${p['name'] ?? 'Produit'}'),
                            subtitle: Text(countText(p['quantity'], 'vendu(s)')),
                            trailing: Text('${_n(num.tryParse('${p['sales']}') ?? 0)} F'),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: (MediaQuery.sizeOf(context).width - 32) / 2,
      child: Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: const TextStyle(color: Colors.black54)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            ],
          ),
        ),
      ),
    );
  }
}
