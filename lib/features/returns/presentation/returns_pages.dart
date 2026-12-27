import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/format/date_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../return_labels.dart';

/// Demandes de retour des clients.
///
/// Boutique ([admin] faux) : ses demandes, à accepter ou refuser.
/// Équipe ([admin] vrai) : toutes les demandes ; elle peut aussi décider
/// à la place de la boutique et clore un retour accepté une fois réglé.
class ReturnsPage extends ConsumerStatefulWidget {
  const ReturnsPage({required this.admin, super.key});

  final bool admin;

  @override
  ConsumerState<ReturnsPage> createState() => _ReturnsPageState();
}

class _ReturnsPageState extends ConsumerState<ReturnsPage> {
  // Équipe : seulement les demandes à traiter, ou tout.
  bool _onlyOpen = true;
  bool _busy = false;
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = widget.admin
        ? await client.rpc(
            'admin_returns',
            params: {'p_status': _onlyOpen ? 'REQUESTED' : null},
          )
        : await client.rpc('seller_returns');
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  void _reload() => setState(() => _future = _load());

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  /// Accepter : confirmation simple. Refuser : un motif est obligatoire.
  /// Clore (équipe) : note facultative.
  Future<void> _decide(Map<String, dynamic> row, {required bool accept, bool close = false}) async {
    if (_busy) return;
    final note = TextEditingController();
    final noteRequired = !accept;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(close
            ? 'Clore ce retour ?'
            : accept
                ? 'Accepter le retour ?'
                : 'Refuser le retour ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${row['product_name'] ?? 'Article'} · ${row['order_ref'] ?? ''}'),
            const SizedBox(height: 8),
            Text(close
                ? 'Le retour est réglé : le client est prévenu qu’il est clos.'
                : accept
                    ? 'Le client est prévenu que son retour est accepté.'
                    : 'Le client verra le motif du refus.'),
            TextField(
              controller: note,
              maxLength: 500,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                labelText: noteRequired ? 'Motif du refus' : 'Note (facultatif)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(
            onPressed: () => Navigator.pop(d, true),
            child: Text(close
                ? 'Clore'
                : accept
                    ? 'Accepter'
                    : 'Refuser'),
          ),
        ],
      ),
    );
    final text = note.text.trim();
    note.dispose();
    if (ok != true || !mounted) return;
    if (noteRequired && text.isEmpty) {
      _say('Indiquez le motif du refus : le client le verra.');
      return;
    }
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _busy = true);
    try {
      await client.rpc(
        widget.admin ? 'admin_decide_return' : 'seller_decide_return',
        params: {
          'p_return_id': row['id'],
          'p_accept': accept,
          'p_note': text.isEmpty ? null : text,
        },
      );
      _say(close
          ? 'Retour clos, le client est prévenu.'
          : accept
              ? 'Retour accepté, le client est prévenu.'
              : 'Retour refusé, le client est prévenu.');
    } catch (e) {
      _say(friendlyErrorWith('Décision impossible', e));
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _reload();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.admin ? 'Retours clients (équipe)' : 'Retours clients'),
        actions: [
          if (widget.admin)
            TextButton(
              onPressed: () => setState(() {
                _onlyOpen = !_onlyOpen;
                _future = _load();
              }),
              child: Text(_onlyOpen ? 'Voir tout' : 'À traiter'),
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
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(friendlyError(snapshot.error), textAlign: TextAlign.center),
                    const SizedBox(height: 8),
                    TextButton(onPressed: _reload, child: const Text('Réessayer')),
                  ],
                ),
              ),
            );
          }
          final rows = snapshot.data ?? const <Map<String, dynamic>>[];
          if (rows.isEmpty) {
            return const Center(child: Text('Aucune demande de retour.'));
          }
          return RefreshIndicator(
            onRefresh: () async => _reload(),
            child: ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: rows.length,
              itemBuilder: (_, i) => _card(rows[i]),
            ),
          );
        },
      ),
    );
  }

  Widget _card(Map<String, dynamic> r) {
    final status = r['status']?.toString();
    final open = returnCanBeDecided(status);
    final closable = widget.admin && returnCanBeClosed(status);
    final quantity = int.tryParse('${r['quantity'] ?? ''}');
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${r['product_name'] ?? 'Article'}${quantity != null && quantity > 1 ? ' × $quantity' : ''}',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: open ? AppColors.red : null,
              ),
            ),
            Text(
              [
                if ((r['order_ref']?.toString() ?? '').isNotEmpty) '${r['order_ref']}',
                if (widget.admin && (r['shop_name']?.toString() ?? '').isNotEmpty) '${r['shop_name']}',
                'Client : ${r['customer_first_name'] ?? 'Client'}',
                frDateTime(r['created_at']),
              ].where((s) => s.isNotEmpty).join(' · '),
            ),
            const SizedBox(height: 4),
            Text('Motif du client : ${r['reason'] ?? '-'}'),
            const SizedBox(height: 4),
            Text(
              returnStatusWithNote(status, r['decision_note']),
              style: TextStyle(
                fontWeight: FontWeight.w600,
                color: status == 'REJECTED'
                    ? AppColors.red
                    : status == 'APPROVED' || status == 'CLOSED'
                        ? AppColors.green
                        : null,
              ),
            ),
            if (open) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _decide(r, accept: true),
                    icon: const Icon(Icons.check),
                    label: const Text('Accepter'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _decide(r, accept: false),
                    icon: const Icon(Icons.close),
                    label: const Text('Refuser'),
                  ),
                ],
              ),
            ],
            if (closable) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _busy ? null : () => _decide(r, accept: true, close: true),
                icon: const Icon(Icons.task_alt),
                label: const Text('Clore le retour'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
