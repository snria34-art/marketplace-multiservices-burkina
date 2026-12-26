import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/format/date_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';

/// Statuts de seller_payouts (contrainte seller_payouts_status_check).
const payoutStatusLabels = <String, String>{
  'PENDING': 'En attente',
  'PAID': 'Payé',
  'FAILED': 'Échoué',
};

/// Moyens Mobile Money acceptés par request_seller_payout_secure.
const payoutProviderLabels = <String, String>{
  'ORANGE_MONEY': 'Orange Money',
  'WAVE': 'Wave',
  'MOOV_MONEY': 'Moov Money',
};

/// Messages clairs des refus du serveur pour les versements.
const _payoutErrors = <String, String>{
  'payout_reference_required': 'Indiquez la référence de la transaction.',
  'payout_reference_too_long': 'Référence trop longue (200 caractères au plus).',
  'payout_reason_required': 'Indiquez le motif de l’échec.',
  'payout_not_pending': 'Cette demande a déjà été traitée. Actualisez la page.',
  'payout_not_found': 'Demande de versement introuvable. Actualisez la page.',
  'payout_status_invalid': 'Filtre invalide. Actualisez la page.',
};

String _payoutError(Object error) {
  final text = error.toString();
  for (final entry in _payoutErrors.entries) {
    if (text.contains(entry.key)) return entry.value;
  }
  return friendlyError(error);
}

/// Retraits demandés par les vendeurs. L'App n'envoie aucun argent :
/// l'équipe paie hors de l'App (Orange Money, Wave, Moov) puis note ici
/// la référence de la transaction, ou le motif de l'échec.
class AdminPayoutsPage extends ConsumerStatefulWidget {
  const AdminPayoutsPage({super.key});

  @override
  ConsumerState<AdminPayoutsPage> createState() => _AdminPayoutsPageState();
}

class _AdminPayoutsPageState extends ConsumerState<AdminPayoutsPage> {
  /// null = tous les statuts.
  String? _status = 'PENDING';
  late Future<List<Map<String, dynamic>>> _future;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) {
      throw StateError('Authentification requise.');
    }
    final rows = await client.rpc(
      'admin_list_seller_payouts',
      params: {'p_status': _status},
    );
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  void _reload() => setState(() => _future = _load());

  Future<String?> _ask({
    required String title,
    required String label,
    required String hint,
    required String confirm,
    required String summary,
    int maxLength = 200,
  }) async {
    final controller = TextEditingController();
    final value = await showDialog<String>(
      context: context,
      builder: (_) => StatefulBuilder(
        builder: (dialogContext, setDialogState) {
          final text = controller.text.trim();
          return AlertDialog(
            title: Text(title),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(summary),
                const SizedBox(height: 12),
                TextField(
                  controller: controller,
                  autofocus: true,
                  maxLength: maxLength,
                  maxLines: maxLength > 200 ? 3 : 1,
                  onChanged: (_) => setDialogState(() {}),
                  decoration: InputDecoration(
                    labelText: label,
                    hintText: hint,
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
                onPressed: text.isEmpty
                    ? null
                    : () => Navigator.pop(dialogContext, text),
                child: Text(confirm),
              ),
            ],
          );
        },
      ),
    );
    controller.dispose();
    return value;
  }

  String _summary(Map<String, dynamic> row) {
    final provider = payoutProviderLabels[row['provider']?.toString()] ??
        row['provider']?.toString() ??
        'Mobile Money';
    final phone = row['phone']?.toString() ?? '';
    return '${_shopName(row)} : ${fcfaText(row['amount'])} par $provider'
        '${phone.isEmpty ? '' : ' au $phone'}.';
  }

  Future<void> _markPaid(Map<String, dynamic> row) async {
    final id = row['payout_id']?.toString() ?? '';
    if (_working || id.isEmpty) return;
    final reference = await _ask(
      title: 'Marquer payé',
      label: 'Référence de la transaction',
      hint: 'N° de transaction Orange Money, Wave ou Moov',
      confirm: 'Marquer payé',
      summary: '${_summary(row)}\nNotez ce versement seulement après l’avoir '
          'envoyé vous-même : l’App n’envoie pas d’argent.',
    );
    if (!mounted || reference == null || reference.isEmpty) return;
    await _run(
      () async => await ref.read(supabaseProvider)!.rpc(
        'admin_mark_seller_payout_paid',
        params: {'p_payout_id': id, 'p_provider_reference': reference},
      ),
      'Versement noté payé. Le vendeur est prévenu.',
    );
  }

  Future<void> _markFailed(Map<String, dynamic> row) async {
    final id = row['payout_id']?.toString() ?? '';
    if (_working || id.isEmpty) return;
    final reason = await _ask(
      title: 'Marquer échoué',
      label: 'Motif (visible par le vendeur)',
      hint: 'Ex. : numéro Mobile Money injoignable',
      confirm: 'Marquer échoué',
      summary: '${_summary(row)}\nLe montant reviendra sur le solde du vendeur.',
      maxLength: 500,
    );
    if (!mounted || reason == null || reason.isEmpty) return;
    await _run(
      () async => await ref.read(supabaseProvider)!.rpc(
        'admin_mark_seller_payout_failed',
        params: {'p_payout_id': id, 'p_reason': reason},
      ),
      'Versement noté échoué. Le vendeur est prévenu.',
    );
  }

  Future<void> _run(Future<dynamic> Function() action, String success) async {
    if (_working) return;
    if (ref.read(supabaseProvider) == null) return;
    // Décision financière : code personnel exigé (contrôlé aussi côté serveur).
    final confirmed = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Confirmez ce versement avec votre code.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _working = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(success)),
      );
      _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Opération refusée. ${_payoutError(error)}')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  static String _shopName(Map<String, dynamic> row) {
    for (final key in const ['shop_name', 'business_name', 'seller_name']) {
      final value = row[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return value;
    }
    return 'Vendeur';
  }

  @override
  Widget build(BuildContext context) {
    const filters = <(String?, String)>[
      ('PENDING', 'En attente'),
      ('PAID', 'Payés'),
      ('FAILED', 'Échoués'),
      (null, 'Tous'),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Retraits des vendeurs'),
        actions: [
          IconButton(
            tooltip: 'Actualiser',
            onPressed: _working ? null : _reload,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Wrap(
              spacing: 8,
              children: [
                for (final f in filters)
                  ChoiceChip(
                    label: Text(f.$2),
                    selected: _status == f.$1,
                    onSelected: _working
                        ? null
                        : (_) {
                            setState(() {
                              _status = f.$1;
                              _future = _load();
                            });
                          },
                  ),
              ],
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text(
              'Payez d’abord le vendeur hors de l’App, puis notez ici la '
              'référence. L’App n’envoie aucun argent.',
              style: TextStyle(fontSize: 13),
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
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Chargement impossible. ${_payoutError(snapshot.error!)}',
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 12),
                          FilledButton.icon(
                            onPressed: _reload,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Réessayer'),
                          ),
                        ],
                      ),
                    ),
                  );
                }
                final items = snapshot.data ?? const <Map<String, dynamic>>[];
                if (items.isEmpty) {
                  return Center(
                    child: Text(_status == 'PENDING'
                        ? 'Aucune demande de retrait en attente.'
                        : 'Aucune demande de retrait.'),
                  );
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    _reload();
                    await _future;
                  },
                  child: ListView.separated(
                    padding: const EdgeInsets.all(12),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (_, index) => _tile(items[index]),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _tile(Map<String, dynamic> row) {
    final status = row['status']?.toString() ?? '';
    final provider = payoutProviderLabels[row['provider']?.toString()] ??
        row['provider']?.toString() ??
        'Mobile Money';
    final phone = row['phone']?.toString() ?? '';
    final reference = row['provider_reference']?.toString() ?? '';
    final reason = row['failure_reason']?.toString() ?? '';
    final requested = frDateTime(row['requested_at']);
    final paid = frDateTime(row['paid_at']);
    final lines = <String>[
      'Statut : ${payoutStatusLabels[status] ?? 'Inconnu'}',
      '$provider · ${phone.isEmpty ? 'téléphone non renseigné' : phone}',
      if (requested.isNotEmpty) 'Demandé le $requested',
      if (status == 'PAID' && paid.isNotEmpty) 'Payé le $paid',
      if (status == 'PAID' && reference.isNotEmpty) 'Référence : $reference',
      if (status == 'FAILED' && reason.isNotEmpty) 'Motif : $reason',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              isThreeLine: true,
              leading: CircleAvatar(
                child: Icon(switch (status) {
                  'PAID' => Icons.check_circle_outline,
                  'FAILED' => Icons.error_outline,
                  _ => Icons.hourglass_empty,
                }),
              ),
              title: Text('${_shopName(row)} • ${fcfaText(row['amount'])}'),
              subtitle: Text(lines.join('\n')),
            ),
            if (status == 'PENDING')
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _working ? null : () => _markPaid(row),
                      icon: const Icon(Icons.check),
                      label: const Text('Marquer payé'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _working ? null : () => _markFailed(row),
                      icon: const Icon(Icons.close),
                      label: const Text('Marquer échoué'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
