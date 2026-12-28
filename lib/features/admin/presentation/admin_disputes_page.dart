import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/orders/order_receipt_dialog.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../disputes/presentation/dispute_pages.dart' show disputeStatusLabels;
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/format/status_text.dart';

String _f(Object? v) => fcfaText(v);

String _err(Object e) {
  final t = e.toString();
  const m = {
    'amount_above_refundable': 'Montant supérieur à ce qui reste remboursable.',
    'order_not_paid': 'Commande non payée : rien à rembourser.',
    'resolution_required': 'Expliquez la décision (5 caractères minimum).',
    'dispute_closed': 'Ce litige est déjà clos.',
    'personal_code_required': 'Code personnel requis.',
    'admin_required': 'Réservé aux administrateurs.',
  };
  for (final x in m.entries) {
    if (t.contains(x.key)) return x.value;
  }
  return friendlyError(e);
}

/// Admin : liste des litiges.
class AdminDisputesPage extends ConsumerStatefulWidget {
  const AdminDisputesPage({super.key});

  @override
  ConsumerState<AdminDisputesPage> createState() => _AdminDisputesPageState();
}

class _AdminDisputesPageState extends ConsumerState<AdminDisputesPage> {
  String? _status = 'OPEN';
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final d = await client.rpc('admin_disputes', params: {'p_status': _status});
    return [for (final x in (d is List ? d : const [])) if (x is Map) Map<String, dynamic>.from(x)];
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Litiges')),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(8),
            child: Row(
              children: [
                for (final s in const [('OPEN', 'Ouverts'), ('UNDER_REVIEW', 'En examen'), ('RESOLVED', 'Résolus'), ('REJECTED', 'Rejetés'), (null, 'Tous')])
                  Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(s.$2),
                      selected: _status == s.$1,
                      onSelected: (_) => setState(() {
                        _status = s.$1;
                        _future = _load();
                      }),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: FutureBuilder<List<Map<String, dynamic>>>(
              future: _future,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError) return Center(child: Text(_err(snap.error!)));
                final list = snap.data ?? const [];
                if (list.isEmpty) return const Center(child: Text('Aucun litige.'));
                return RefreshIndicator(
                  onRefresh: () async => setState(() => _future = _load()),
                  child: ListView(
                    children: [
                      for (final d in list)
                        ListTile(
                          leading: const Icon(Icons.gavel_outlined),
                          title: Text('${d['order_ref']} · ${d['customer'] ?? ''}'),
                          subtitle: Text('${d['reason']}\n${d['shops'] ?? ''} · ${_f(d['total'])} · '
                              '${countText(d['messages'], 'message(s)')}, ${countText(d['evidence'], 'preuve(s)')}'),
                          isThreeLine: true,
                          trailing: Text(disputeStatusLabels[d['status']] ?? '${d['status']}'),
                          onTap: () async {
                            await context.push('/admin/litiges/${d['id']}');
                            if (mounted) setState(() => _future = _load());
                          },
                        ),
                    ],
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

/// Admin : détail d'un litige et décision.
class AdminDisputeDetailPage extends ConsumerStatefulWidget {
  const AdminDisputeDetailPage({super.key, required this.disputeId});

  final String disputeId;

  @override
  ConsumerState<AdminDisputeDetailPage> createState() => _AdminDisputeDetailPageState();
}

class _AdminDisputeDetailPageState extends ConsumerState<AdminDisputeDetailPage> {
  late Future<Map<String, dynamic>> _future = _load();
  final _msg = TextEditingController();

  @override
  void dispose() {
    _msg.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const {};
    final d = await client.rpc('admin_dispute_detail', params: {'p_dispute_id': widget.disputeId});
    return d is Map ? Map<String, dynamic>.from(d) : const {};
  }

  void _snack(String t) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));

  Future<void> _call(String fn, Map<String, dynamic> params, String ok) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc(fn, params: params);
      if (!mounted) return;
      _snack(ok);
      setState(() => _future = _load());
    } catch (e) {
      if (mounted) _snack(_err(e));
    }
  }

  Future<void> _decide(String decision, num refundable) async {
    final amount = TextEditingController(text: decision == 'REFUND' ? '${refundable.round()}' : '');
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(decision == 'REFUND' ? 'Rembourser le client' : 'Rejeter le litige'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (decision == 'REFUND')
              TextField(
                controller: amount,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: 'Montant (FCFA)',
                  helperText: 'Remboursable : ${_f(refundable)} (total ou partiel)',
                ),
              ),
            TextField(
              controller: text,
              minLines: 2,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Décision expliquée au client'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Valider')),
        ],
      ),
    );
    final a = parseFcfa(amount.text);
    final t = text.text.trim();
    amount.dispose();
    text.dispose();
    if (ok != true || !mounted) return;
    if (decision == 'REFUND' && a == null) {
      _snack('Montant invalide. Indiquez un montant en FCFA, ex. 5 000.');
      return;
    }
    final confirmed = await confirmWithPersonalCode(context, ref,
        reason: 'Décision sur un litige : confirmez avec votre code.');
    if (!confirmed || !mounted) return;
    await _call('admin_resolve_dispute', {
      'p_dispute_id': widget.disputeId,
      'p_decision': decision,
      'p_amount': decision == 'REFUND' ? a : null,
      'p_resolution': t,
    }, decision == 'REFUND'
        ? 'Remboursement créé : validez-le dans Remboursements.'
        : 'Litige rejeté.');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Litige')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(_err(snap.error!)));
          final data = snap.data ?? const {};
          final d = data['dispute'] is Map ? Map<String, dynamic>.from(data['dispute'] as Map) : <String, dynamic>{};
          final receipt = data['receipt'] is Map ? Map<String, dynamic>.from(data['receipt'] as Map) : <String, dynamic>{};
          final customer = data['customer'] is Map ? data['customer'] as Map : const {};
          final open = d['status'] == 'OPEN' || d['status'] == 'UNDER_REVIEW';
          final refundable = num.tryParse('${data['refundable']}') ?? 0;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Card(
                child: ListTile(
                  title: Text('${receipt['ref']} · ${disputeStatusLabels[d['status']] ?? d['status']}'),
                  subtitle: Text('Motif : ${d['reason']}\n'
                      'Client : ${customer['name'] ?? '—'} ${customer['phone'] ?? ''}\n'
                      'Payé ${_f(data['paid'])} · déjà remboursé ${_f(data['refunded'])}'
                      '${d['resolution'] == null ? '' : '\nDécision : ${d['resolution']}'}'),
                  isThreeLine: true,
                ),
              ),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(orderReceiptText(receipt)),
                ),
              ),
              if ((data['evidence'] as List? ?? const []).isNotEmpty) ...[
                const Text('Preuves', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final e in (data['evidence'] as List).whereType<Map>())
                  ListTile(dense: true, leading: const Icon(Icons.attach_file),
                      title: Text('${evidenceTypeLabel(e['type'])} · ${e['author']}')),
              ],
              const Text('Échanges', style: TextStyle(fontWeight: FontWeight.w700)),
              for (final m in (data['messages'] as List? ?? const []).whereType<Map>())
                ListTile(
                  dense: true,
                  title: Text('${m['author']}'),
                  subtitle: Text('${m['body'] ?? ''}'),
                ),
              if ((data['refunds'] as List? ?? const []).isNotEmpty) ...[
                const Text('Remboursements', style: TextStyle(fontWeight: FontWeight.w700)),
                for (final r in (data['refunds'] as List).whereType<Map>())
                  ListTile(dense: true, title: Text('${_f(r['amount'])} · ${refundStatusLabel(r['status'])}'), subtitle: Text('${r['reason']}')),
              ],
              if (open) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: _msg,
                  minLines: 1,
                  maxLines: 4,
                  decoration: InputDecoration(
                    labelText: 'Message au client (et à la boutique)',
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                      icon: const Icon(Icons.send),
                      onPressed: () async {
                        final t = _msg.text.trim();
                        if (t.isEmpty) return;
                        _msg.clear();
                        await _call('admin_dispute_message',
                            {'p_dispute_id': widget.disputeId, 'p_body': t}, 'Message envoyé.');
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                if (d['status'] == 'OPEN')
                  OutlinedButton.icon(
                    onPressed: () => _call('admin_review_dispute', {'p_dispute_id': widget.disputeId},
                        'Litige en examen : la boutique peut répondre.'),
                    icon: const Icon(Icons.storefront_outlined),
                    label: const Text('Mettre en examen avec la boutique'),
                  ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  onPressed: refundable > 0 ? () => _decide('REFUND', refundable) : null,
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Rembourser (total ou partiel)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () => _decide('REJECT', refundable),
                  icon: const Icon(Icons.block),
                  label: const Text('Rejeter le litige'),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
