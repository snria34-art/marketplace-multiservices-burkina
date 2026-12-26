// ignore_for_file: use_build_context_synchronously  (le helper _say vérifie context.mounted)
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../seller/presentation/seller_products_page.dart' show sellerProductsRepositoryProvider;
import '../../../core/format/input_parse.dart';

const sampleStatusLabels = <String, String>{
  'REQUESTED': 'En attente du vendeur',
  'ACCEPTED': 'Accepté : écrivez à la boutique pour convenir de la remise',
  'REJECTED': 'Refusé',
  'SENT': 'Remis',
  'CANCELLED': 'Annulé',
};

String sampleErrorLabel(Object e) {
  final t = e.toString();
  if (t.contains('feature_disabled')) return 'Cette fonction n’est pas disponible pour le moment.';
  if (t.contains('sample_already_requested')) return 'Vous avez déjà demandé un échantillon pour ce produit.';
  if (t.contains('sample_unavailable')) return 'Aucun échantillon n’est proposé pour ce produit.';
  if (t.contains('own_product')) return 'Vous ne pouvez pas demander un échantillon de votre propre produit.';
  if (t.contains('not_your_product')) return 'Ce produit n’est pas à vous.';
  if (t.contains('price_invalid')) return 'Prix invalide.';
  if (t.contains('request_not_found')) return 'Demande introuvable ou déjà traitée.';
  return 'Une erreur est survenue. Réessayez.';
}

List<Map<String, dynamic>> _maps(dynamic r) =>
    [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];

void _say(BuildContext c, String t) {
  if (c.mounted) ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));
}

/// Liste non chargée : message clair et bouton pour réessayer.
Widget _loadError(Object? error, VoidCallback onRetry) => Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Text(sampleErrorLabel(error ?? ''), textAlign: TextAlign.center),
          const SizedBox(height: 12),
          FilledButton(onPressed: onRetry, child: const Text('Réessayer')),
        ]),
      ),
    );

/// Bouton « Demander un échantillon » sur la fiche produit (invisible si non proposé).
class SampleRequestCard extends ConsumerStatefulWidget {
  const SampleRequestCard({super.key, required this.productId});
  final String productId;

  @override
  ConsumerState<SampleRequestCard> createState() => _SampleRequestCardState();
}

class _SampleRequestCardState extends ConsumerState<SampleRequestCard> {
  num? _price;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    // Visiteur non connecté : la base refuse l'appel (erreur 401 à chaque
    // fiche ouverte). L'échantillon se demande de toute façon connecté.
    if (client == null || client.auth.currentUser == null) return;
    try {
      final r = await client.rpc('product_sample_info', params: {'p_product_id': widget.productId});
      if (r is Map && r['price'] is num && mounted) setState(() => _price = r['price'] as num);
    } catch (_) {}
  }

  Future<void> _ask() async {
    final note = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Demander un échantillon'),
        content: TextField(
          controller: note,
          maxLength: 300,
          decoration: const InputDecoration(labelText: 'Message pour le vendeur (facultatif)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Envoyer')),
        ],
      ),
    );
    if (go != true || !mounted) return;
    try {
      await ref.read(supabaseProvider)!.rpc('request_sample',
          params: {'p_product_id': widget.productId, 'p_note': note.text.trim()});
      _say(context, 'Demande envoyée. Vous serez prévenu de la réponse.');
    } catch (e) {
      _say(context, sampleErrorLabel(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final price = _price;
    if (price == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      child: ListTile(
        leading: const Icon(Icons.inventory_2_outlined),
        title: const Text('Échantillon disponible'),
        subtitle: Text('Prix de l’échantillon : ${price.round()} FCFA, fixé par le vendeur.'),
        trailing: OutlinedButton(onPressed: _ask, child: const Text('Demander')),
      ),
    );
  }
}

/// Acheteur : mes demandes d'échantillon.
class MySamplesPage extends ConsumerStatefulWidget {
  const MySamplesPage({super.key});

  @override
  ConsumerState<MySamplesPage> createState() => _MySamplesPageState();
}

class _MySamplesPageState extends ConsumerState<MySamplesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('my_sample_requests'));
  }

  Future<void> _cancel(String id) async {
    try {
      await ref.read(supabaseProvider)!.rpc('cancel_sample_request', params: {'p_id': id});
    } catch (e) {
      if (!mounted) return;
      _say(context, sampleErrorLabel(e));
    }
    if (!mounted) return;
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes échantillons')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _loadError(snap.error, () => setState(() => _future = _load()));
          }
          final list = snap.data ?? const [];
          if (list.isEmpty) return const Center(child: Text('Aucune demande d’échantillon.'));
          return ListView(padding: const EdgeInsets.all(12), children: [
            for (final r in list)
              Card(
                child: ListTile(
                  title: Text((r['product_name'] ?? '').toString()),
                  subtitle: Text('${r['shop_name'] ?? ''}\n${sampleStatusLabels[r['status']] ?? r['status']}'),
                  isThreeLine: true,
                  trailing: (r['status'] == 'REQUESTED' || r['status'] == 'ACCEPTED')
                      ? TextButton(onPressed: () => _cancel('${r['id']}'), child: const Text('Annuler'))
                      : null,
                ),
              ),
          ]);
        },
      ),
    );
  }
}

/// Vendeur : proposer un échantillon et répondre aux demandes.
class SellerSamplesPage extends ConsumerStatefulWidget {
  const SellerSamplesPage({super.key});

  @override
  ConsumerState<SellerSamplesPage> createState() => _SellerSamplesPageState();
}

class _SellerSamplesPageState extends ConsumerState<SellerSamplesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('seller_sample_requests'));
  }

  Future<void> _answer(String id, String status) async {
    try {
      await ref.read(supabaseProvider)!.rpc('seller_answer_sample', params: {'p_id': id, 'p_status': status});
    } catch (e) {
      if (!mounted) return;
      _say(context, sampleErrorLabel(e));
    }
    if (!mounted) return;
    setState(() => _future = _load());
  }

  Future<void> _offer() async {
    final repo = ref.read(sellerProductsRepositoryProvider);
    if (repo == null) return;
    List<Map<String, dynamic>> products;
    try {
      products = await repo.products();
    } catch (e) {
      _say(context, sampleErrorLabel(e));
      return;
    }
    if (!mounted) return;
    String? chosen;
    final price = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, set) => AlertDialog(
          title: const Text('Proposer un échantillon'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              hint: const Text('Produit'),
              initialValue: chosen,
              items: [
                for (final p in products)
                  DropdownMenuItem(value: '${p['id']}', child: Text('${p['name']}', overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => set(() => chosen = v),
            ),
            TextField(
              controller: price,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Prix de l’échantillon (FCFA)'),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    if (go != true || !mounted) return;
    if (chosen == null) {
      _say(context, 'Choisissez un article.');
      return;
    }
    final samplePrice = parseFcfa(price.text, allowZero: true);
    if (samplePrice == null) {
      _say(context, 'Prix invalide. Indiquez un montant en FCFA, ex. 500 (0 si gratuit).');
      return;
    }
    try {
      await ref.read(supabaseProvider)!.rpc('seller_set_sample', params: {
        'p_product_id': chosen,
        'p_price': samplePrice,
        'p_active': true,
      });
      _say(context, 'Échantillon proposé.');
    } catch (e) {
      _say(context, sampleErrorLabel(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Échantillons')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _offer,
        icon: const Icon(Icons.add),
        label: const Text('Proposer'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return _loadError(snap.error, () => setState(() => _future = _load()));
          }
          final list = snap.data ?? const [];
          if (list.isEmpty) return const Center(child: Text('Aucune demande pour le moment.'));
          return ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
            for (final r in list)
              Card(
                child: ListTile(
                  title: Text('${r['product_name']} · ${r['buyer_label']}'),
                  subtitle: Text([
                    if ((r['note'] ?? '').toString().isNotEmpty) '« ${r['note']} »',
                    sampleStatusLabels[r['status']] ?? '${r['status']}',
                  ].join('\n')),
                  isThreeLine: (r['note'] ?? '').toString().isNotEmpty,
                  trailing: switch (r['status']) {
                    'REQUESTED' => Row(mainAxisSize: MainAxisSize.min, children: [
                        TextButton(onPressed: () => _answer('${r['id']}', 'REJECTED'), child: const Text('Refuser')),
                        FilledButton(onPressed: () => _answer('${r['id']}', 'ACCEPTED'), child: const Text('Accepter')),
                      ]),
                    'ACCEPTED' => FilledButton(
                        onPressed: () => _answer('${r['id']}', 'SENT'), child: const Text('Remis')),
                    _ => null,
                  },
                ),
              ),
          ]);
        },
      ),
    );
  }
}
