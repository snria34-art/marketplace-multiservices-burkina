import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';

const _roleLabels = {
  'SELLER': 'Fournisseur',
  'RESTAURANT': 'Restaurant',
  'COURIER': 'Livreur',
  'SERVICE_PROVIDER': 'Prestataire',
  'MECHANIC': 'Mécanicien',
  'TRANSPORT_COMPANY': 'Transporteur',
  'DRIVER': 'Chauffeur',
  'SUPPORT': 'Support',
  'MODERATOR': 'Modérateur',
  'FINANCE': 'Finance',
  'LOGISTICS_ADMIN': 'Logistique',
  'ADMIN': 'Admin',
  'SUPER_ADMIN': 'Super admin',
};

/// Qui s'est connecté, quel jour, à quelle heure (journées ouvertes par code).
class AdminWorkSessionsPage extends ConsumerStatefulWidget {
  const AdminWorkSessionsPage({super.key});

  @override
  ConsumerState<AdminWorkSessionsPage> createState() =>
      _AdminWorkSessionsPageState();
}

class _AdminWorkSessionsPageState extends ConsumerState<AdminWorkSessionsPage> {
  int _days = 1; // 1 = aujourd'hui, 7 = 7 derniers jours, 30
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final today = DateTime.now();
    String day(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final rows = await client.rpc('admin_work_sessions', params: {
      'p_from': day(today.subtract(Duration(days: _days - 1))),
      'p_to': day(today),
    });
    return (rows as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  String _time(Object? raw) {
    final d = DateTime.tryParse(raw?.toString() ?? '')?.toLocal();
    if (d == null) return '—';
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Future<void> _resetCode(Map<String, dynamic> row) async {
    final reasonController = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Réinitialiser le code de ${row['display_name']} ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'La personne devra créer un nouveau code à sa prochaine '
              'ouverture de l’App. Vérifiez son identité avant.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: reasonController,
              decoration: const InputDecoration(
                labelText: 'Motif (obligatoire)',
                hintText: 'Ex. téléphone perdu, identité vérifiée par appel',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, reasonController.text.trim()),
            child: const Text('Réinitialiser'),
          ),
        ],
      ),
    );
    reasonController.dispose();
    if (reason == null || !mounted) return;
    if (reason.length < 5) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Indiquez un motif d’au moins 5 caractères.')),
      );
      return;
    }

    // Action sensible pour l'administrateur aussi.
    final ok = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Confirmez la réinitialisation avec votre propre code.',
    );
    if (!ok || !mounted) return;

    try {
      await ref.read(supabaseProvider)?.rpc('admin_reset_personal_code', params: {
        'p_user': row['user_id'],
        'p_reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Code réinitialisé.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Réinitialisation impossible. ${friendlyError(error)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Connexions des professionnels')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 1, label: Text('Aujourd’hui')),
                ButtonSegment(value: 7, label: Text('7 jours')),
                ButtonSegment(value: 30, label: Text('30 jours')),
              ],
              selected: {_days},
              onSelectionChanged: (value) => setState(() {
                _days = value.first;
                _future = _load();
              }),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snapshot.hasError) {
                  return Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text('Chargement impossible. ${friendlyError(snapshot.error)}'),
                    ),
                  );
                }
                final rows = snapshot.data ?? const [];
                if (rows.isEmpty) {
                  return const Center(child: Text('Aucune connexion sur la période.'));
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    final next = _load();
                    setState(() => _future = next);
                    await next;
                  },
                  child: ListView.separated(
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final row = rows[i];
                      final roles = (row['roles'] is List ? row['roles'] as List : const [])
                          .map((r) => _roleLabels[r] ?? r.toString())
                          .join(', ');
                      final failed = (row['failed_today'] as num?)?.toInt() ?? 0;
                      return ListTile(
                        title: Text(row['display_name']?.toString() ?? '—'),
                        subtitle: Text(
                          '$roles\n${row['work_date']} · arrivée ${_time(row['started_at'])}'
                          ' · dernière activité ${_time(row['last_seen_at'])}'
                          ' · ${row['unlock_count']} ouverture(s)'
                          '${row['ended_at'] != null ? ' · départ ${_time(row['ended_at'])}${row['end_reason'] == 'AUTO_CLOSE' ? ' (fermeture auto)' : ''}' : ''}',
                        ),
                        isThreeLine: true,
                        trailing: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (failed > 0)
                              Text(
                                '$failed erreur(s)',
                                style: const TextStyle(
                                  color: AppColors.danger,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            IconButton(
                              tooltip: 'Réinitialiser le code',
                              icon: const Icon(Icons.lock_reset),
                              onPressed: () => _resetCode(row),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
