import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';

/// Litiges ouverts en retard : vendeur sans réponse après 48 h, arbitrage non
/// traité après 72 h. Lecture seule, réservée au propriétaire (contrôle côté base).
class OwnerDisputeDeadlinesPage extends ConsumerStatefulWidget {
  const OwnerDisputeDeadlinesPage({super.key});

  @override
  ConsumerState<OwnerDisputeDeadlinesPage> createState() =>
      _OwnerDisputeDeadlinesPageState();
}

class _OwnerDisputeDeadlinesPageState
    extends ConsumerState<OwnerDisputeDeadlinesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('owner_dispute_deadlines');
    if (rows is! List) return const [];
    return [
      for (final r in rows)
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  void _refresh() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Délais des litiges'),
        actions: [
          IconButton(
            onPressed: _refresh,
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualiser',
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: TextButton(
                onPressed: _refresh,
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final items = snapshot.data ?? const <Map<String, dynamic>>[];
          final overdueCount = items
              .where((d) =>
                  d['vendor_overdue'] == true || d['arbitration_overdue'] == true)
              .length;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                color: overdueCount == 0
                    ? const Color(0xFFEAF7EE)
                    : const Color(0xFFFFF1F0),
                child: ListTile(
                  leading: Icon(
                    overdueCount == 0
                        ? Icons.check_circle_outline
                        : Icons.warning_amber_rounded,
                  ),
                  title: Text(
                    overdueCount == 0
                        ? 'Aucun litige en retard.'
                        : '$overdueCount litige(s) en retard sur ${items.length} ouvert(s).',
                  ),
                  subtitle: const Text('Vendeur : 48 h pour répondre. Arbitrage : 72 h.'),
                ),
              ),
              const SizedBox(height: 8),
              if (items.isEmpty)
                const Text('Aucun litige ouvert.')
              else
                for (final d in items) _DisputeDeadlineTile(row: d),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => context.push('/admin/litiges'),
                icon: const Icon(Icons.gavel_outlined),
                label: const Text('Ouvrir les litiges'),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DisputeDeadlineTile extends StatelessWidget {
  const _DisputeDeadlineTile({required this.row});

  final Map<String, dynamic> row;

  @override
  Widget build(BuildContext context) {
    final orderId = row['order_id']?.toString() ?? '';
    final shortId = orderId.length > 8 ? orderId.substring(0, 8) : orderId;
    final reason = row['reason']?.toString() ?? '';
    final status = row['status']?.toString() ?? '-';
    final hours = row['hours_open'] is num ? (row['hours_open'] as num).toInt() : 0;
    final details = [
      'Statut : $status · ouvert depuis $hours h',
      if (reason.isNotEmpty) 'Motif : $reason',
      if (row['vendor_overdue'] == true) 'Vendeur sans réponse depuis 48 h.',
      if (row['arbitration_overdue'] == true) 'Arbitrage à traiter : plus de 72 h.',
    ];
    return Card(
      child: ListTile(
        leading: const Icon(Icons.gavel_outlined),
        title: Text('Commande $shortId'),
        subtitle: Text(details.join('\n')),
      ),
    );
  }
}
