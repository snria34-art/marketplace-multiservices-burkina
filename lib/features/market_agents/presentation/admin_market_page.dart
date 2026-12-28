import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/theme/app_colors.dart';
import '../data/market_agent_repository.dart';
import '../market_agent_labels.dart';
import 'market_dialogs.dart';
import '../../../core/format/status_text.dart';

/// Côté équipe : agents d'achat, listes des 30 derniers jours, raisons des
/// refus et frais de l'agent. Sans téléphone ni adresse des clients.
class AdminMarketPage extends ConsumerStatefulWidget {
  const AdminMarketPage({super.key});

  @override
  ConsumerState<AdminMarketPage> createState() => _AdminMarketPageState();
}

class _AdminMarketPageState extends ConsumerState<AdminMarketPage> {
  late Future<Map<String, dynamic>> _future = _load();

  Future<Map<String, dynamic>> _load() async =>
      await ref.read(marketAgentRepositoryProvider)?.adminOverview() ?? const <String, dynamic>{};

  Future<void> _setFee(num current) async {
    final repo = ref.read(marketAgentRepositoryProvider);
    if (repo == null) return;
    final amount = await askMarketAmount(
      context,
      'Frais de l’agent par liste',
      help: 'Payés par le client à la livraison. Réservé à la propriétaire.',
      initial: current,
    );
    if (amount == null || !mounted) return;
    try {
      await repo.setAgentFee(amount);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Frais enregistrés.')));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(marketErrorMessage(error))));
    }
  }

  Map<String, dynamic> _map(Object? raw) => raw is Map ? Map<String, dynamic>.from(raw) : const {};

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Courses au marché'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
            tooltip: 'Actualiser',
          ),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(marketErrorMessage(snap.error!)));
          final data = snap.data ?? const {};
          final byStatus = _map(data['by_status']);
          final refusals = _map(data['refusals']);
          final recent = data['recent'] is List ? data['recent'] as List : const [];
          final fee = num.tryParse('${data['agent_fee']}') ?? 0;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.badge_outlined, color: AppColors.green),
                      title: Text(countText(data['agents'] ?? 0, 'agent(s) validé(s)')),
                      subtitle: Text('${countText(data['agents_pending'] ?? 0, 'demande(s)')} à vérifier'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => context.push('/admin/partenaires'),
                    ),
                    ListTile(
                      leading: const Icon(Icons.payments_outlined, color: AppColors.green),
                      title: Text('Frais de l’agent : ${fcfaText(fee)} par liste'),
                      trailing: const Icon(Icons.edit_outlined),
                      onTap: () => _setFee(fee),
                    ),
                  ],
                ),
              ),
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                child: Text('30 derniers jours', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in byStatus.entries) Chip(label: Text('${marketStatusLabel(e.key)} : ${e.value}')),
                  if (byStatus.isEmpty) const Text('Aucune liste.'),
                ],
              ),
              if (refusals.isNotEmpty) ...[
                const Padding(
                  padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                  child: Text('Raisons des refus', style: TextStyle(fontWeight: FontWeight.w700)),
                ),
                for (final e in refusals.entries) Text('${marketRefuseReasons[e.key] ?? e.key} : ${e.value}'),
              ],
              const Padding(
                padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                child: Text('Dernières listes', style: TextStyle(fontWeight: FontWeight.w700)),
              ),
              for (final raw in recent)
                if (raw is Map)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      '${raw['agent_name'] ?? 'Agent'} • ${raw['market']} • ${marketDateText(raw['market_date'])}',
                    ),
                    subtitle: Text(
                      '${countText(raw['items_count'], 'produit(s)')}, ${fcfaText(raw['budget'])}'
                      '${raw['spent_amount'] == null ? '' : ', dépensé ${fcfaText(raw['spent_amount'])}'}'
                      ' • ${marketStatusLabel('${raw['status']}')}',
                    ),
                  ),
            ],
          );
        },
      ),
    );
  }
}
