import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../models/refund_allocation.dart';

/// Ventilation d'un remboursement par article (AUD-02).
///
/// Obligatoire avant `admin_begin_refund` : le serveur refuse d'exécuter un
/// remboursement dont les allocations n'égalent pas exactement le montant.
class AdminRefundAllocationPage extends ConsumerStatefulWidget {
  const AdminRefundAllocationPage({
    super.key,
    required this.refundId,
    required this.refundAmount,
  });

  final String refundId;
  final int refundAmount;

  @override
  ConsumerState<AdminRefundAllocationPage> createState() => _AdminRefundAllocationPageState();
}

class _LineState {
  _LineState(this.candidate);

  final RefundAllocationCandidate candidate;
  int quantity = 0;
  RefundFunding funding = RefundFunding.seller;
  final amount = TextEditingController();
  final commission = TextEditingController(text: '0');

  void dispose() {
    amount.dispose();
    commission.dispose();
  }
}

class _AdminRefundAllocationPageState extends ConsumerState<AdminRefundAllocationPage> {
  late Future<List<_LineState>> _future;
  List<_LineState> _lines = const [];
  final _platformAmount = TextEditingController(text: '0');
  bool _saving = false;
  bool _prefilledFromCustomer = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void dispose() {
    for (final line in _lines) {
      line.dispose();
    }
    _platformAmount.dispose();
    super.dispose();
  }

  Future<List<_LineState>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) throw StateError('Connexion Supabase indisponible.');

    final rows = await client.rpc(
      'get_refund_allocation_candidates',
      params: {'p_refund_id': widget.refundId},
    );
    final candidates = (rows is List ? rows : const [])
        .map((row) => RefundAllocationCandidate.fromRow(Map<String, dynamic>.from(row as Map)))
        .toList();

    // Les noms de produits sont un confort d'affichage : un refus RLS ne
    // bloque pas la ventilation.
    var names = <String, String>{};
    if (candidates.isNotEmpty) {
      try {
        final items = await client
            .from('order_items')
            .select('id,product_name')
            .inFilter('id', candidates.map((c) => c.orderItemId).toList());
        names = {
          for (final row in items) row['id'].toString(): row['product_name']?.toString() ?? '',
        };
      } catch (_) {}
    }

    _lines = candidates.map((c) => _LineState(c.withProductName(names[c.orderItemId]))).toList();

    // Préremplissage avec les articles choisis par le client. L'admin reste
    // libre de corriger : seule la ventilation validée fait foi.
    try {
      final requested = await client.rpc(
        'get_refund_request_items',
        params: {'p_refund_id': widget.refundId},
      );
      if (requested is List) {
        for (final row in requested.whereType<Map>()) {
          final itemId = row['order_item_id']?.toString();
          final quantity = parseXofAmount(row['quantity']);
          final amount = parseXofAmount(row['requested_amount']);
          final line = _lines.where((l) => l.candidate.orderItemId == itemId).firstOrNull;
          if (line == null || quantity == null || amount == null) continue;
          line.quantity = quantity.clamp(0, line.candidate.orderedQuantity);
          line.amount.text = amount.toString();
        }
        _prefilledFromCustomer = requested.isNotEmpty;
      }
    } catch (_) {
      // Ancienne demande sans détail d'articles : saisie manuelle.
    }
    return _lines;
  }

  List<RefundAllocationDraft> _drafts() {
    final drafts = <RefundAllocationDraft>[];
    for (final line in _lines) {
      if (line.quantity <= 0) continue;
      drafts.add(RefundAllocationDraft.item(
        orderItemId: line.candidate.orderItemId,
        quantity: line.quantity,
        customerAmount: int.tryParse(line.amount.text.trim()) ?? 0,
        funding: line.funding,
        commissionReversalAmount: int.tryParse(line.commission.text.trim()) ?? 0,
      ));
    }
    final platform = int.tryParse(_platformAmount.text.trim()) ?? 0;
    if (platform > 0) drafts.add(RefundAllocationDraft.platformAdjustment(platform));
    return drafts;
  }

  int get _allocatedTotal => _drafts().fold(0, (sum, d) => sum + d.customerAmount);

  Future<void> _submit() async {
    final drafts = _drafts();
    final errors = validateRefundAllocations(
      refundAmount: widget.refundAmount,
      drafts: drafts,
      candidates: _lines.map((l) => l.candidate).toList(),
    );
    if (errors.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(errors.first)));
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Figer la ventilation ?'),
        content: const Text(
          'Les allocations deviennent immuables. Seuls les vendeurs des articles '
          'sélectionnés seront débités lors de la comptabilisation.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Valider')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _saving = true);
    try {
      final client = ref.read(supabaseProvider);
      if (client == null) throw StateError('Connexion Supabase indisponible.');
      await client.rpc('set_refund_allocations', params: {
        'p_refund_id': widget.refundId,
        'p_allocations': drafts.map((d) => d.toJson()).toList(),
      });
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Ventilation refusée : $error')),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _setQuantity(_LineState line, int quantity) {
    setState(() {
      line.quantity = quantity.clamp(0, line.candidate.orderedQuantity);
      line.amount.text = line.candidate.suggestedAmount(line.quantity).toString();
    });
  }

  @override
  Widget build(BuildContext context) {
    final digitsOnly = [FilteringTextInputFormatter.digitsOnly];

    return Scaffold(
      appBar: AppBar(title: const Text('Ventiler le remboursement')),
      body: FutureBuilder<List<_LineState>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Chargement impossible : ${snapshot.error}'));
          }

          final total = _allocatedTotal;
          final balanced = total == widget.refundAmount;

          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                color: balanced
                    ? Theme.of(context).colorScheme.primaryContainer
                    : Theme.of(context).colorScheme.errorContainer,
                child: ListTile(
                  title: Text('Remboursement : ${widget.refundAmount} F'),
                  subtitle: Text('Ventilé : $total F'
                      '${balanced ? '' : ' • reste ${widget.refundAmount - total} F'}'),
                ),
              ),
              if (_prefilledFromCustomer)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 4),
                  child: Text('Prérempli avec les articles choisis par le client.'),
                ),
              const SizedBox(height: 8),
              for (final line in _lines)
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          line.candidate.productName?.isNotEmpty == true
                              ? line.candidate.productName!
                              : 'Article ${line.candidate.orderItemId.substring(0, 8)}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        Text('${line.candidate.orderedQuantity} commandé(s) • ${line.candidate.lineTotal} F'),
                        Row(
                          children: [
                            const Text('Quantité remboursée'),
                            const Spacer(),
                            IconButton(
                              onPressed: line.quantity > 0 ? () => _setQuantity(line, line.quantity - 1) : null,
                              icon: const Icon(Icons.remove_circle_outline),
                            ),
                            Text('${line.quantity}'),
                            IconButton(
                              onPressed: line.quantity < line.candidate.orderedQuantity
                                  ? () => _setQuantity(line, line.quantity + 1)
                                  : null,
                              icon: const Icon(Icons.add_circle_outline),
                            ),
                          ],
                        ),
                        if (line.quantity > 0) ...[
                          TextField(
                            controller: line.amount,
                            keyboardType: TextInputType.number,
                            inputFormatters: digitsOnly,
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(labelText: 'Montant rendu au client (F)'),
                          ),
                          const SizedBox(height: 8),
                          SegmentedButton<RefundFunding>(
                            segments: const [
                              ButtonSegment(value: RefundFunding.seller, label: Text('Charge vendeur')),
                              ButtonSegment(value: RefundFunding.platform, label: Text('Charge plateforme')),
                            ],
                            selected: {line.funding},
                            onSelectionChanged: (value) => setState(() => line.funding = value.first),
                          ),
                          if (line.funding == RefundFunding.seller)
                            TextField(
                              controller: line.commission,
                              keyboardType: TextInputType.number,
                              inputFormatters: digitsOnly,
                              onChanged: (_) => setState(() {}),
                              decoration: const InputDecoration(
                                labelText: 'Commission reversée au vendeur (F)',
                                helperText: 'Réduit d\'autant le débit net du vendeur.',
                              ),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextField(
                    controller: _platformAmount,
                    keyboardType: TextInputType.number,
                    inputFormatters: digitsOnly,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      labelText: 'Geste / frais à la charge de la plateforme (F)',
                      helperText: 'Livraison, geste commercial : aucun vendeur débité.',
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: _saving || !balanced ? null : _submit,
                icon: const Icon(Icons.lock_outline),
                label: Text(_saving ? 'Enregistrement…' : 'Valider la ventilation'),
              ),
            ],
          );
        },
      ),
    );
  }
}
