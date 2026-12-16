import 'package:material_ui/material_ui.dart';
import '../../../core/format/fcfa_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';

/// Saisie de la référence Wave et de la justification (propriétaire uniquement).
class _WaveReconcileDialog extends StatefulWidget {
  const _WaveReconcileDialog();

  @override
  State<_WaveReconcileDialog> createState() => _WaveReconcileDialogState();
}

class _WaveReconcileDialogState extends State<_WaveReconcileDialog> {
  final _reference = TextEditingController();
  final _note = TextEditingController();

  @override
  void dispose() {
    _reference.dispose();
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Confirmer le remboursement Wave'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: _reference,
            decoration: const InputDecoration(
              labelText: 'Référence Wave',
              hintText: 'Référence donnée par Wave',
            ),
          ),
          TextField(
            controller: _note,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Justification',
              hintText: 'Au moins 10 caractères',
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
          onPressed: () => Navigator.pop(
            context,
            (_reference.text.trim(), _note.text.trim()),
          ),
          child: const Text('Confirmer'),
        ),
      ],
    );
  }
}

class AdminRefundsPage extends ConsumerStatefulWidget {
  const AdminRefundsPage({super.key});

  @override
  ConsumerState<AdminRefundsPage> createState() => _AdminRefundsPageState();
}

class _AdminRefundsPageState extends ConsumerState<AdminRefundsPage> {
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

    final rows = await client.rpc('get_admin_refunds');
    if (rows is! List) return const [];
    final items = rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();

    // Le dossier comptable reste PENDING_ALLOCATION jusqu'à la comptabilisation :
    // on distingue « à ventiler » de « ventilé, à comptabiliser ».
    for (final item in items) {
      if (item['accounting_status']?.toString() != 'PENDING_ALLOCATION') continue;
      final status = item['refund_status']?.toString();
      if (status != 'APPROVED' && status != 'PROCESSING' && status != 'COMPLETED') continue;
      try {
        item['allocations_balanced'] = await client.rpc(
          'get_refund_allocation_status',
          params: {'p_refund_id': item['refund_id']},
        ) == true;
      } catch (_) {
        item['allocations_balanced'] = false;
      }
    }
    return items;
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  Future<void> _approve(String refundId) async {
    await _runAction(
      () async {
        final client = ref.read(supabaseProvider);
        if (client == null) throw StateError('Connexion Supabase indisponible.');
        return await client.rpc(
          'admin_approve_refund',
          params: {'p_refund_id': refundId},
        );
      },
      'Demande approuvée.',
    );
  }

  Future<void> _reject(String refundId) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Refuser le remboursement'),
        content: TextField(
          controller: controller,
          maxLines: 4,
          decoration: const InputDecoration(labelText: 'Motif'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Refuser'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || reason == null) return;

    await _runAction(
      () async {
        final client = ref.read(supabaseProvider);
        if (client == null) throw StateError('Connexion Supabase indisponible.');
        return await client.rpc(
          'admin_reject_refund',
          params: {
            'p_refund_id': refundId,
            'p_reason': reason.isEmpty ? null : reason,
          },
        );
      },
      'Demande refusée.',
    );
  }

  Future<void> _completeManual(String refundId) async {
    final controller = TextEditingController();
    final reference = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirmer le remboursement fournisseur'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Référence fournisseur',
            hintText: 'Référence CinetPay / opérateur',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || reference == null || reference.isEmpty) return;

    await _runAction(
      () async {
        final client = ref.read(supabaseProvider);
        if (client == null) throw StateError('Connexion Supabase indisponible.');
        return await client.rpc(
          'admin_complete_manual_refund',
          params: {
            'p_refund_id': refundId,
            'p_provider_reference': reference,
          },
        );
      },
      'Remboursement fournisseur confirmé.',
    );
  }
  Future<void> _reconcileWave(String refundId) async {
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => const _WaveReconcileDialog(),
    );
    if (!mounted || result == null) return;
    final reference = result.$1;
    final note = result.$2;
    if (reference.isEmpty || reference.length > 200) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Référence Wave requise (200 caractères maximum).')),
      );
      return;
    }
    if (note.length < 10 || note.length > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Le motif doit compter entre 10 et 500 caractères.')),
      );
      return;
    }

    await _runAction(
      () async {
        final client = ref.read(supabaseProvider);
        if (client == null) throw StateError('Connexion Supabase indisponible.');
        return await client.rpc(
          'admin_reconcile_wave_refund',
          params: {
            'p_refund_id': refundId,
            'p_provider_refund_reference': reference,
            'p_confirmation_note': note,
          },
        );
      },
      'Remboursement Wave confirmé.',
    );
  }

  Future<void> _execute(String refundId) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;

    await _runAction(() async {
      final response = await client.functions.invoke(
        'execute-payment-refund',
        body: {'refund_id': refundId},
      );
      return response.data;
    }, 'Remboursement traité.');
  }

  Future<void> _runAction(
    Future<dynamic> Function() action,
    String success,
  ) async {
    if (_working) return;
    // Décision financière : code personnel exigé (contrôlé aussi côté serveur).
    final confirmed = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Confirmez cette décision de remboursement avec votre code.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _working = true);

    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(success)),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Opération refusée : $error')),
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Remboursements'),
        actions: [
          IconButton(
            onPressed: _working ? null : _refresh,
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
            return Center(child: Text('Accès impossible : ${snapshot.error}'));
          }

          final items = snapshot.data ?? const <Map<String, dynamic>>[];
          if (items.isEmpty) {
            return const Center(child: Text('Aucune demande de remboursement.'));
          }

          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, index) {
              final row = items[index];
              final status = row['refund_status']?.toString() ?? '-';
              final provider = row['provider']?.toString() ?? '-';
              final amount = fcfaText(row['amount']);
              final reason = row['reason']?.toString() ?? '';
              final id = row['refund_id']?.toString() ?? '';
              final accounting = row['accounting_status']?.toString();
              final pendingAccounting = accounting == 'PENDING_ALLOCATION';
              final allocated = row['allocations_balanced'] == true;
              final needsAllocation = pendingAccounting && !allocated;

              return Card(
                child: ListTile(
                  isThreeLine: true,
                  leading: CircleAvatar(
                    child: Icon(
                      status == 'COMPLETED'
                          ? Icons.check_circle_outline
                          : Icons.currency_exchange_outlined,
                    ),
                  ),
                  title: Text(
                    '${row['customer_name']?.toString() ?? 'Client'} • $amount',
                  ),
                  subtitle: Text(
                    'Statut : $status • Fournisseur : $provider\n$reason',
                  ),
                  trailing: PopupMenuButton<String>(
                    enabled: !_working && id.isNotEmpty,
                    onSelected: (value) {
                      if (value == 'approve') _approve(id);
                      if (value == 'reject') _reject(id);
                      if (value == 'execute') _execute(id);
                      if (value == 'manual_complete') _completeManual(id);
                      if (value == 'wave_reconcile') _reconcileWave(id);
                    },
                    itemBuilder: (_) => [
                      if (status == 'REQUESTED')
                        const PopupMenuItem(
                          value: 'approve',
                          child: Text('Approuver'),
                        ),
                      if (status == 'REQUESTED' || status == 'APPROVED')
                        const PopupMenuItem(
                          value: 'reject',
                          child: Text('Refuser'),
                        ),
                      if (needsAllocation &&
                          (status == 'APPROVED' || status == 'PROCESSING' || status == 'COMPLETED'))
                        const PopupMenuItem(
                          value: 'allocate',
                          child: Text('Ventiler par article'),
                        ),
                      if (pendingAccounting && allocated && status == 'COMPLETED')
                        const PopupMenuItem(
                          value: 'reconcile',
                          child: Text('Comptabiliser (ledger vendeur)'),
                        ),
                      if (status == 'APPROVED' || status == 'FAILED' || status == 'PROCESSING')
                        const PopupMenuItem(
                          value: 'execute',
                          child: Text('Exécuter'),
                        ),
                      if (provider == 'CINETPAY' &&
                          (status == 'APPROVED' ||
                              status == 'PROCESSING' ||
                              status == 'FAILED'))
                        const PopupMenuItem(
                          value: 'manual_complete',
                          child: Text('Confirmer remboursement manuel'),
                        ),
                      if (provider == 'WAVE' && status == 'PROCESSING')
                        const PopupMenuItem(
                          value: 'wave_reconcile',
                          child: Text('Confirmer remboursement Wave'),
                        ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
