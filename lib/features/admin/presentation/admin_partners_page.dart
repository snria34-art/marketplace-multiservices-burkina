import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';

/// Validation des vendeurs (et de leurs boutiques) et des livreurs.
class AdminPartnersPage extends ConsumerStatefulWidget {
  const AdminPartnersPage({super.key});

  @override
  ConsumerState<AdminPartnersPage> createState() => _AdminPartnersPageState();
}

class _AdminPartnersPageState extends ConsumerState<AdminPartnersPage> {
  late Future<List<Map<String, dynamic>>> _sellers = _load('admin_pending_sellers');
  late Future<List<Map<String, dynamic>>> _couriers = _load('admin_pending_couriers');

  Future<List<Map<String, dynamic>>> _load(String fn) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc(fn);
    if (rows is! List) return const [];
    return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
  }

  void _reload() => setState(() {
        _sellers = _load('admin_pending_sellers');
        _couriers = _load('admin_pending_couriers');
      });

  Future<void> _decide({
    required String fn,
    required Map<String, dynamic> params,
    required bool approve,
    required String label,
  }) async {
    String? reason;
    if (!approve) {
      reason = await showDialog<String>(context: context, builder: (_) => const _ReasonDialog());
      if (!mounted || reason == null) return;
    }
    final ok = await confirmWithPersonalCode(context, ref, reason: label);
    if (!mounted || !ok) return;
    try {
      await ref.read(supabaseProvider)!.rpc(fn, params: {
        ...params,
        'p_approve': approve,
        'p_reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(approve ? 'Validé.' : 'Refusé : le demandeur est prévenu.')),
      );
      _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Décision impossible : $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Valider les partenaires'),
          bottom: const TabBar(tabs: [Tab(text: 'Vendeurs'), Tab(text: 'Livreurs')]),
          actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh))],
        ),
        body: TabBarView(
          children: [
            _List(
              future: _sellers,
              empty: 'Aucune demande vendeur.',
              builder: (s) {
                final shops = (s['shops'] as List? ?? const []).whereType<Map>().toList();
                final docs = (s['documents'] as List? ?? const []).whereType<Map>().toList();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${s['business_name']}',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        Text('Tél. ${s['business_phone'] ?? '—'}'),
                        Text('Boutiques : ${shops.isEmpty ? 'aucune' : shops.map((e) => e['name']).join(', ')}'),
                        Text('Pièces : ${docs.isEmpty ? 'aucune' : docs.map((e) => e['type']).join(', ')}'),
                        const SizedBox(height: 8),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            OutlinedButton(
                              onPressed: () => _decide(
                                fn: 'admin_review_seller',
                                params: {'p_seller_id': s['seller_id']},
                                approve: false,
                                label: 'Refuser ce vendeur',
                              ),
                              child: const Text('Refuser'),
                            ),
                            const SizedBox(width: 8),
                            FilledButton(
                              onPressed: () => _decide(
                                fn: 'admin_review_seller',
                                params: {'p_seller_id': s['seller_id']},
                                approve: true,
                                label: 'Valider ce vendeur',
                              ),
                              child: const Text('Valider'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            _List(
              future: _couriers,
              empty: 'Aucune demande livreur.',
              builder: (c) => Card(
                child: ListTile(
                  title: Text('${c['display_name']}'),
                  subtitle: Text('${c['vehicle_type']} • ${c['zone']} • ${c['phone']}'),
                  trailing: Wrap(
                    spacing: 4,
                    children: [
                      IconButton(
                        tooltip: 'Refuser',
                        icon: const Icon(Icons.close),
                        onPressed: () => _decide(
                          fn: 'admin_review_courier',
                          params: {'p_user_id': c['user_id']},
                          approve: false,
                          label: 'Refuser ce livreur',
                        ),
                      ),
                      IconButton(
                        tooltip: 'Valider',
                        icon: const Icon(Icons.check, color: Color(0xFF1FA83C)),
                        onPressed: () => _decide(
                          fn: 'admin_review_courier',
                          params: {'p_user_id': c['user_id']},
                          approve: true,
                          label: 'Valider ce livreur',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _List extends StatelessWidget {
  const _List({required this.future, required this.empty, required this.builder});

  final Future<List<Map<String, dynamic>>> future;
  final String empty;
  final Widget Function(Map<String, dynamic>) builder;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text('Chargement impossible : ${snapshot.error}'));
        }
        final rows = snapshot.data ?? const <Map<String, dynamic>>[];
        if (rows.isEmpty) return Center(child: Text(empty));
        return ListView.separated(
          padding: const EdgeInsets.all(12),
          itemCount: rows.length,
          separatorBuilder: (_, _) => const SizedBox(height: 8),
          itemBuilder: (_, i) => builder(rows[i]),
        );
      },
    );
  }
}

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Motif du refus'),
      content: TextField(
        controller: _c,
        maxLength: 200,
        decoration: const InputDecoration(hintText: 'Ex. pièce d’identité illisible'),
        onChanged: (_) => setState(() {}),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: _c.text.trim().length < 5 ? null : () => Navigator.pop(context, _c.text.trim()),
          child: const Text('Refuser'),
        ),
      ],
    );
  }
}
