import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';

/// Durées d'autorisation acceptées par la base (admin_review_seller_access_request_v2).
const sellerAccessDurations = <String, String>{
  '24h': '24 heures',
  '48h': '48 heures',
  '10d': '10 jours',
  '1m': '1 mois',
  '2m': '2 mois',
  '3m': '3 mois',
  '4m': '4 mois',
  '5m': '5 mois',
  '1y': '1 an',
  '2y': '2 ans',
  'indefinite': 'Sans limite',
};

/// Demandes d'accès vendeur en attente d'appel de confirmation.
/// L'approbation exige une confirmation téléphonique documentée et le code personnel.
class AdminSellerAccessPage extends ConsumerStatefulWidget {
  const AdminSellerAccessPage({super.key});

  @override
  ConsumerState<AdminSellerAccessPage> createState() =>
      _AdminSellerAccessPageState();
}

class _AdminSellerAccessPageState extends ConsumerState<AdminSellerAccessPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  bool _working = false;

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc(
      'admin_list_seller_access_requests',
      params: {'p_status': 'PENDING_ADMIN_CALL', 'p_limit': 100},
    );
    if (rows is! List) return const [];
    return [
      for (final r in rows)
        if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  void _refresh() => setState(() => _future = _load());

  Future<void> _decide(Map<String, dynamic> row, {required bool approve}) async {
    final requestId = row['request_id']?.toString();
    if (requestId == null || requestId.isEmpty || _working) return;

    final decision = await showDialog<(String?, String)>(
      context: context,
      builder: (_) => _SellerAccessDecisionDialog(approve: approve),
    );
    if (!mounted || decision == null) return;

    if (approve) {
      final shopName = row['shop_name']?.toString() ?? 'boutique';
      final confirmed = await confirmWithPersonalCode(
        context,
        ref,
        reason: 'Accorder l’accès à la boutique « $shopName »',
      );
      if (!mounted || !confirmed) return;
    }

    setState(() => _working = true);
    try {
      await ref.read(supabaseProvider)!.rpc(
        'admin_review_seller_access_request_v2',
        params: {
          'p_request_id': requestId,
          'p_approve': approve,
          'p_phone_confirmation_notes': decision.$2,
          'p_duration_option': approve ? decision.$1 : null,
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(approve ? 'Accès accordé.' : 'Demande refusée.')),
      );
      _refresh();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Décision refusée : $error')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  static String _dateLabel(Object? value) {
    final date = DateTime.tryParse('$value')?.toLocal();
    if (date == null) return '-';
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Accès vendeurs à valider'),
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
          if (items.isEmpty) {
            return const Center(child: Text('Aucune demande en attente d’appel.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) => _requestCard(items[index]),
          );
        },
      ),
    );
  }

  Widget _requestCard(Map<String, dynamic> row) {
    final scopes =
        (row['requested_scopes'] as List?)?.map((e) => '$e').join(', ') ?? '-';
    final phone = row['requester_phone']?.toString() ?? '';
    final hasConversation = row['has_conversation'] == true;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${row['shop_name'] ?? 'Boutique'} · demandé le ${_dateLabel(row['submitted_at'])}',
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text('Demandeur : ${row['requester_name'] ?? 'sans nom'}'),
            Text('Téléphone : ${phone.isEmpty ? 'non renseigné' : phone}'),
            Text('Accès demandés : $scopes'),
            const SizedBox(height: 4),
            Text('Motif : ${row['reason'] ?? ''}'),
            Text('Message du titulaire : ${row['owner_message'] ?? ''}'),
            if (!hasConversation)
              const Padding(
                padding: EdgeInsets.only(top: 6),
                child: Text(
                  'Aucune conversation administrative liée : approbation impossible.',
                  style: TextStyle(color: Color(0xFFE5322D)),
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                  onPressed: _working || !hasConversation
                      ? null
                      : () => _decide(row, approve: true),
                  child: const Text('Accorder l’accès'),
                ),
                OutlinedButton(
                  onPressed: _working ? null : () => _decide(row, approve: false),
                  child: const Text('Refuser'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Saisie de la durée (approbation) et de la confirmation téléphonique.
class _SellerAccessDecisionDialog extends StatefulWidget {
  const _SellerAccessDecisionDialog({required this.approve});

  final bool approve;

  @override
  State<_SellerAccessDecisionDialog> createState() =>
      _SellerAccessDecisionDialogState();
}

class _SellerAccessDecisionDialogState
    extends State<_SellerAccessDecisionDialog> {
  String _duration = '24h';
  final _notes = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  void _save() {
    if (_notes.text.trim().length < 10) {
      setState(() => _error = 'Décrivez l’appel de confirmation (10 caractères minimum).');
      return;
    }
    Navigator.pop(
      context,
      (widget.approve ? _duration : null, _notes.text.trim()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.approve ? 'Accorder l’accès' : 'Refuser la demande'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.approve) ...[
            const Text('Durée de l’accès'),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final entry in sellerAccessDurations.entries)
                  ChoiceChip(
                    label: Text(entry.value),
                    selected: _duration == entry.key,
                    onSelected: (_) => setState(() => _duration = entry.key),
                  ),
              ],
            ),
            const SizedBox(height: 12),
          ],
          TextField(
            controller: _notes,
            maxLines: 3,
            decoration: InputDecoration(
              labelText: 'Confirmation téléphonique',
              hintText: 'Personne appelée, heure, et ce qui a été confirmé',
              errorText: _error,
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: _save,
          child: Text(widget.approve ? 'Accorder' : 'Refuser'),
        ),
      ],
    );
  }
}
