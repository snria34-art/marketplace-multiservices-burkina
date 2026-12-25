import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/security/security_messages.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';

/// Couleur d'un niveau d'alerte.
Color fraudSeverityColor(String? severity) => switch (severity) {
      'CRITICAL' => AppColors.redDark,
      'HIGH' => AppColors.danger,
      'MEDIUM' => AppColors.warning,
      _ => AppColors.info,
    };

/// Résumé lisible des détails d'une alerte.
String fraudDetails(Map<String, dynamic>? metadata) {
  if (metadata == null || metadata.isEmpty) return '';
  const labels = {
    'cancelled_30d': 'commandes annulées sur 30 jours',
    'unpaid_24h': 'commandes impayées sur 24 h',
    'other_accounts': 'autres comptes avec ce téléphone',
  };
  return metadata.entries
      .map((e) => labels.containsKey(e.key) ? '${e.value} ${labels[e.key]}' : '${e.key} : ${e.value}')
      .join(' · ');
}

/// Alertes anti-fraude pour les administrateurs.
class AdminSecurityPage extends ConsumerStatefulWidget {
  const AdminSecurityPage({super.key});

  @override
  ConsumerState<AdminSecurityPage> createState() => _AdminSecurityPageState();
}

class _AdminSecurityPageState extends ConsumerState<AdminSecurityPage> {
  bool _openOnly = true;
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('admin_fraud_events', params: {
      'p_open_only': _openOnly,
      'p_limit': 200,
    });
    return (rows as List).map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  void _reload() => setState(() => _future = _load());

  Future<void> _markReviewed(String id) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(supabaseProvider)!.rpc('admin_review_fraud_event', params: {'p_event_id': id});
      messenger.showSnackBar(const SnackBar(content: Text('Alerte marquée comme traitée.')));
      _reload();
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text('Action refusée. ${friendlyError(error)}')));
    }
  }

  Future<void> _suspend(Map<String, dynamic> event) async {
    final controller = TextEditingController(text: event['label']?.toString() ?? '');
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Suspendre ce compte ?'),
        content: TextField(
          controller: controller,
          maxLines: 3,
          decoration: const InputDecoration(labelText: 'Motif', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(d, controller.text.trim()),
            child: const Text('Suspendre'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || reason == null || reason.isEmpty) return;
    // Le serveur exige aussi le code personnel pour changer un statut de compte.
    final codeOk = await confirmWithPersonalCode(context, ref, reason: 'Confirmez la suspension avec votre code.');
    if (!mounted || !codeOk) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(supabaseProvider)!.rpc('admin_set_account_status', params: {
        'p_user_id': event['user_id'],
        'p_status': 'SUSPENDED',
        'p_reason': reason,
      });
      await ref.read(supabaseProvider)!.rpc('admin_review_fraud_event', params: {'p_event_id': event['id']});
      messenger.showSnackBar(const SnackBar(content: Text('Compte suspendu.')));
      _reload();
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(securityErrorMessage(error) ?? 'Suspension refusée. ${friendlyError(error)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Sécurité et fraude'),
        actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh))],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: true, label: Text('À traiter')),
                ButtonSegment(value: false, label: Text('Toutes')),
              ],
              selected: {_openOnly},
              onSelectionChanged: (s) {
                _openOnly = s.first;
                _reload();
              },
            ),
          ),
          const _ProtectionsCard(),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) {
                  return Center(child: Text('Chargement impossible. ${friendlyError(snap.error)}'));
                }
                final events = snap.data ?? const [];
                if (events.isEmpty) {
                  return const Center(child: Text('Aucune alerte à traiter. ✓'));
                }
                return RefreshIndicator(
                  onRefresh: () async => _reload(),
                  child: ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: events.length,
                    itemBuilder: (context, i) => _eventCard(events[i]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _eventCard(Map<String, dynamic> e) {
    final severity = e['severity']?.toString();
    final color = fraudSeverityColor(severity);
    final created = DateTime.tryParse(e['created_at']?.toString() ?? '')?.toLocal();
    final details = fraudDetails(e['metadata'] is Map ? Map<String, dynamic>.from(e['metadata'] as Map) : null);
    final status = e['account_status']?.toString();
    final reviewed = e['reviewed_at'] != null;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(10)),
                  child: Text(fraudSeverityLabel(severity),
                      style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(e['label']?.toString() ?? '',
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(e['email']?.toString() ?? 'Compte inconnu'),
            if (status != null && status != 'ACTIVE')
              Text('Compte : ${status == 'SUSPENDED' ? 'suspendu' : 'bloqué'}',
                  style: const TextStyle(color: AppColors.danger)),
            if (details.isNotEmpty) Text(details, style: const TextStyle(fontSize: 13)),
            if (created != null)
              Text(
                '${created.day.toString().padLeft(2, '0')}/${created.month.toString().padLeft(2, '0')} '
                '${created.hour.toString().padLeft(2, '0')}:${created.minute.toString().padLeft(2, '0')}',
                style: const TextStyle(fontSize: 12, color: Colors.grey),
              ),
            if (!reviewed)
              Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: () => _markReviewed(e['id'].toString()),
                    icon: const Icon(Icons.check),
                    label: const Text('Traité'),
                  ),
                  if (e['user_id'] != null && (status == null || status == 'ACTIVE'))
                    TextButton.icon(
                      style: TextButton.styleFrom(foregroundColor: AppColors.danger),
                      onPressed: () => _suspend(e),
                      icon: const Icon(Icons.block),
                      label: const Text('Suspendre le compte'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _ProtectionsCard extends StatelessWidget {
  const _ProtectionsCard();

  @override
  Widget build(BuildContext context) {
    return const Card(
      margin: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ExpansionTile(
        leading: Icon(Icons.shield_outlined),
        title: Text('Protections actives'),
        childrenPadding: EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('• Achat dans sa propre boutique bloqué (faux avis, fausses ventes)'),
          Text('• 10 commandes par heure maximum, 5 commandes impayées par jour maximum'),
          Text('• Numéros et liens WhatsApp masqués dans les discussions avec les boutiques'),
          Text('• 30 messages par 5 minutes, 10 questions par heure, 5 signalements par jour'),
          Text('• Une pièce d’identité ne peut servir qu’à un seul compte'),
          Text('• Alerte si un même téléphone de livraison sert à plusieurs comptes'),
          Text('• Avis réservés aux acheteurs livrés, codes de livraison, paiements vérifiés côté serveur'),
        ],
      ),
    );
  }
}
