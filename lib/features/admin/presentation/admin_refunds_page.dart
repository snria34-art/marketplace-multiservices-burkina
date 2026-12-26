import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/fcfa_text.dart';

/// Statuts de la table refunds (contrainte refunds_status_valid), en français.
const _refundStatusLabels = <String, String>{
  'REQUESTED': 'Demandé',
  'PENDING': 'En attente',
  'APPROVED': 'Approuvé',
  'PROCESSING': 'En cours',
  'COMPLETED': 'Remboursé',
  'SUCCEEDED': 'Remboursé',
  'PARTIALLY_REFUNDED': 'Remboursé en partie',
  'FAILED': 'Échec',
  'REJECTED': 'Refusé',
  'CANCELLED': 'Annulé',
};

const _refundProviderLabels = <String, String>{
  'CASH_ON_DELIVERY': 'paiement à la livraison',
  'CINETPAY': 'CinetPay',
  'WAVE': 'Wave',
};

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
    return rows
        .map((row) => Map<String, dynamic>.from(row as Map))
        .toList();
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

  /// [cash] : commande payée à la livraison, remboursée en espèces ou par
  /// Mobile Money hors de l'App. La référence reste obligatoire.
  Future<void> _completeManual(String refundId, {bool cash = false}) async {
    final controller = TextEditingController();
    final reference = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(cash
            ? 'Remboursé en espèces ou Mobile Money'
            : 'Confirmer le remboursement fournisseur'),
        content: TextField(
          controller: controller,
          decoration: InputDecoration(
            labelText: cash ? 'Référence (obligatoire)' : 'Référence fournisseur',
            hintText: cash
                ? 'N° de transaction Mobile Money ou de reçu'
                : 'Référence CinetPay / opérateur',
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
      cash ? 'Remboursement enregistré.' : 'Remboursement fournisseur confirmé.',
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
        SnackBar(content: Text('Opération refusée. ${friendlyError(error)}')),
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
            return Center(child: Text('Accès impossible. ${friendlyError(snapshot.error)}'));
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
              final currency = row['currency']?.toString() ?? 'XOF';
              final amount = currency == 'XOF'
                  ? fcfaText(row['amount'])
                  : '${row['amount'] ?? 0} $currency';
              final reason = row['reason']?.toString() ?? '';
              final id = row['refund_id']?.toString() ?? '';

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
                    'Statut : ${_refundStatusLabels[status] ?? 'Inconnu'} • Fournisseur : '
                    '${_refundProviderLabels[provider] ?? provider}\n$reason',
                  ),
                  trailing: PopupMenuButton<String>(
                    enabled: !_working && id.isNotEmpty,
                    onSelected: (value) {
                      if (value == 'approve') _approve(id);
                      if (value == 'reject') _reject(id);
                      if (value == 'execute') _execute(id);
                      if (value == 'manual_complete') _completeManual(id);
                      if (value == 'cash_complete') _completeManual(id, cash: true);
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
                      if (provider != 'CASH_ON_DELIVERY' && status == 'APPROVED')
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
                      if (provider == 'CASH_ON_DELIVERY' &&
                          (status == 'APPROVED' ||
                              status == 'PROCESSING' ||
                              status == 'FAILED'))
                        const PopupMenuItem(
                          value: 'cash_complete',
                          child: Text('Remboursé en espèces ou Mobile Money'),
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
