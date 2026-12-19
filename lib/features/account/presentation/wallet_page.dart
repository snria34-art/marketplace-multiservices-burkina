import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';

/// Libellé français d'un statut de remboursement.
String refundStatusLabel(String? status) => switch (status) {
      'REQUESTED' => 'Demandé',
      'APPROVED' => 'Accepté',
      'PROCESSING' => 'En cours de versement',
      'PENDING' => 'En attente',
      'COMPLETED' => 'Remboursé',
      'REJECTED' => 'Refusé',
      'FAILED' => 'Échec du versement',
      'CANCELLED' => 'Annulé',
      _ => status ?? '-',
    };

/// Somme des remboursements terminés et en cours (en FCFA).
({num received, num pending}) refundTotals(List<Map<String, dynamic>> rows) {
  num received = 0;
  num pending = 0;
  for (final row in rows) {
    final amount = num.tryParse('${row['amount']}') ?? 0;
    switch (row['status']?.toString()) {
      case 'COMPLETED':
        received += amount;
      case 'REQUESTED' || 'APPROVED' || 'PROCESSING' || 'PENDING':
        pending += amount;
    }
  }
  return (received: received, pending: pending);
}

/// Portefeuille : remboursements reçus et en cours. La plateforme ne conserve
/// pas de solde : l'argent est rendu par le moyen de paiement utilisé.
class WalletPage extends ConsumerStatefulWidget {
  const WalletPage({super.key});

  @override
  ConsumerState<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends ConsumerState<WalletPage> {
  late Future<List<Map<String, dynamic>>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) return const [];
    final rows = await client
        .from('refunds')
        .select('id,order_id,amount,status,reason,created_at,completed_at')
        .order('created_at', ascending: false)
        .limit(100);
    return [for (final r in rows as List) Map<String, dynamic>.from(r as Map)];
  }

  String _date(dynamic raw) {
    final d = DateTime.tryParse('$raw')?.toLocal();
    if (d == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(d.day)}/${two(d.month)}/${d.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Portefeuille')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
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
          final rows = snapshot.data ?? const [];
          final totals = refundTotals(rows);
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Row(
                  children: [
                    Expanded(
                      child: _Tile(
                        label: 'Remboursé',
                        value: '${totals.received.round()} FCFA',
                        color: AppColors.green,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _Tile(
                        label: 'En cours',
                        value: '${totals.pending.round()} FCFA',
                        color: AppColors.warning,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (rows.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: Text('Aucun remboursement pour le moment.')),
                  ),
                for (final row in rows)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.currency_exchange),
                      title: Text('${num.tryParse('${row['amount']}')?.round() ?? 0} FCFA'),
                      subtitle: Text(
                        '${refundStatusLabel(row['status']?.toString())} · ${_date(row['created_at'])}'
                        '${(row['reason']?.toString() ?? '').isEmpty ? '' : '\n${row['reason']}'}',
                      ),
                      isThreeLine: (row['reason']?.toString() ?? '').isNotEmpty,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/orders/${row['order_id']}'),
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

class _Tile extends StatelessWidget {
  const _Tile({required this.label, required this.value, required this.color});

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: color)),
          const SizedBox(height: 4),
          Text(value,
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }
}
