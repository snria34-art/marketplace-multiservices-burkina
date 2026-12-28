import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/orders/order_receipt_dialog.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/status_text.dart';

List<Map<String, dynamic>> _maps(Object? r) =>
    [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];

const orderStatusLabels = <String, String>{
  'PENDING_PAYMENT': 'En attente de paiement',
  'PAID': 'À accepter',
  'CONFIRMED': 'Confirmée',
  'PREPARING': 'En préparation',
  'READY_FOR_PICKUP': 'Prête',
  'PARTIALLY_FULFILLED': 'Partiellement livrée',
  'IN_TRANSIT': 'En livraison',
  'DELIVERED': 'Livrée',
  'CANCELLED': 'Annulée',
  'REFUNDED': 'Remboursée',
  'DISPUTED': 'En litige',
};

/// « (PAID) » → « (À accepter) » dans la liste des boutiques d'une commande.
String translateStatuses(String text) {
  var out = text;
  for (final e in orderStatusLabels.entries) {
    out = out.replaceAll('(${e.key})', '(${e.value})');
  }
  return out;
}

/// Boutiques d'une commande que l'équipe peut encore annuler (rien n'est parti).
List<Map<String, dynamic>> cancellableGroups(Map<String, dynamic> order) => [
      for (final g in _maps(order['groups']))
        if (g['cancellable'] == true && g['id'] != null) g,
    ];

String _fcfa(Object? v) {
  final s = (num.tryParse('$v') ?? 0).round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(' ');
    b.write(s[i]);
  }
  return '$b FCFA';
}

// ---------------------------------------------------------------------------
// Admin → Toutes les commandes
// ---------------------------------------------------------------------------
class AdminOrdersPage extends ConsumerStatefulWidget {
  const AdminOrdersPage({super.key});

  @override
  ConsumerState<AdminOrdersPage> createState() => _AdminOrdersPageState();
}

class _AdminOrdersPageState extends ConsumerState<AdminOrdersPage> {
  final _search = TextEditingController();
  String _status = '';
  List<Map<String, dynamic>> _orders = const [];
  Map<String, dynamic> _counts = const {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait<Object?>([
        client.rpc('admin_orders', params: {
          'p_query': _search.text.trim(),
          'p_status': _status,
          'p_limit': 100,
          'p_offset': 0,
        }),
        client.rpc('admin_order_counts'),
      ]);
      if (!mounted) return;
      setState(() {
        _orders = _maps(results[0]);
        _counts = results[1] is Map ? Map<String, dynamic>.from(results[1] as Map) : const {};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _cancelGroup(Map<String, dynamic> order, Map<String, dynamic> group) async {
    final controller = TextEditingController();
    final reason = await showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text('Annuler ${group['shop'] ?? 'cette boutique'} ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Commande ${order['ref'] ?? ''}. Les articles sont remis en stock, '
              'la boutique et le client sont prévenus. Si le client a payé en ligne, '
              'un remboursement est demandé.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLength: 200,
              decoration: const InputDecoration(labelText: 'Motif (montré au client)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Retour')),
          FilledButton(
            onPressed: () => Navigator.pop(d, controller.text.trim()),
            child: const Text('Annuler la commande'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (reason == null || !mounted) return;
    if (reason.length < 5) {
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Indiquez un motif (5 caractères au moins).')));
      return;
    }
    final confirmed = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Confirmez l’annulation avec votre code.',
    );
    if (!confirmed || !mounted) return;
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client.rpc('admin_cancel_order_group', params: {
        'p_group_id': group['id'],
        'p_reason': reason,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Commande annulée, la boutique et le client sont prévenus.')));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Annulation impossible. ${friendlyError(e)}')));
    }
  }

  Widget _count(String label, String key, Color color) => Expanded(
        child: Column(
          children: [
            Text('${_counts[key] ?? 0}',
                style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: color)),
            Text(label, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: Colors.black54)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Toutes les commandes')),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  children: [
                    _count('Aujourd’hui', 'today', Colors.black87),
                    _count('À préparer', 'to_prepare', AppColors.warning),
                    _count('Attente livreur', 'waiting_courier', AppColors.info),
                    _count('En livraison', 'in_transit', AppColors.green),
                    _count('Litiges', 'disputed', AppColors.danger),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _load(),
              decoration: InputDecoration(
                hintText: 'N° (CMD-000005), client ou boutique',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: IconButton(icon: const Icon(Icons.arrow_forward), onPressed: _load),
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 40,
              child: ListView(
                scrollDirection: Axis.horizontal,
                children: [
                  for (final e in {'': 'Toutes', ...orderStatusLabels}.entries)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(e.value),
                        selected: _status == e.key,
                        onSelected: (_) {
                          setState(() => _status = e.key);
                          _load();
                        },
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            if (_loading)
              const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
            else if (_orders.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Text('Aucune commande.', textAlign: TextAlign.center))
            else
              for (final o in _orders)
                Card(
                  child: ListTile(
                    onTap: () => showOrderReceipt(context, ref, '${o['id']}'),
                    title: Text('${o['ref']} · ${_fcfa(o['total'])}',
                        style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: Text(
                      '${orderStatusLabels[o['status']] ?? o['status']}'
                      '${o['paid'] == true ? ' · payé' : ''} · ${o['customer'] ?? ''}'
                      '${(o['city'] ?? '').toString().isEmpty ? '' : ' · ${o['city']}'}\n'
                      '${translateStatuses('${o['shops'] ?? ''}')}',
                    ),
                    isThreeLine: true,
                    trailing: cancellableGroups(o).isEmpty
                        ? const Icon(Icons.receipt_long_outlined)
                        : PopupMenuButton<Map<String, dynamic>>(
                            tooltip: 'Annuler (motif)',
                            icon: const Icon(Icons.more_vert),
                            onSelected: (g) => _cancelGroup(o, g),
                            itemBuilder: (_) => [
                              for (final g in cancellableGroups(o))
                                PopupMenuItem(
                                  value: g,
                                  child: Text(cancellableGroups(o).length > 1
                                      ? 'Annuler (motif) · ${g['shop'] ?? 'Boutique'}'
                                      : 'Annuler (motif)'),
                                ),
                            ],
                          ),
                  ),
                ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// Admin → Rayons et catégories
// ---------------------------------------------------------------------------
class AdminCategoriesPage extends ConsumerStatefulWidget {
  const AdminCategoriesPage({super.key});

  @override
  ConsumerState<AdminCategoriesPage> createState() => _AdminCategoriesPageState();
}

class _AdminCategoriesPageState extends ConsumerState<AdminCategoriesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    return _maps(await client.rpc('admin_category_tree'));
  }

  static const _errors = {
    'name_taken': 'Ce nom existe déjà.',
    'invalid_name': 'Nom trop court ou trop long.',
  };

  Future<void> _edit({Map<String, dynamic>? type, Map<String, dynamic>? category, String? typeId}) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final isType = typeId == null && category == null;
    final current = isType ? type : category;
    final name = TextEditingController(text: current?['name']?.toString() ?? '');
    final order = TextEditingController(text: current?['sort_order']?.toString() ?? '');
    var active = current?['is_active'] != false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: Text(current == null
              ? (isType ? 'Nouveau rayon' : 'Nouvelle catégorie')
              : (isType ? 'Modifier le rayon' : 'Modifier la catégorie')),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom')),
              TextField(
                controller: order,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Ordre (petit = en premier)'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Visible par les clients'),
                value: active,
                onChanged: (v) => setLocal(() => active = v),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
          ],
        ),
      ),
    );
    final n = name.text.trim();
    final o = int.tryParse(order.text.trim());
    name.dispose();
    order.dispose();
    if (ok != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (isType) {
        await client.rpc('admin_save_category_type', params: {
          'p_name': n,
          'p_sort_order': o,
          'p_active': active,
          'p_id': current?['id'],
        });
      } else {
        await client.rpc('admin_save_category', params: {
          'p_type_id': typeId ?? type?['id'],
          'p_name': n,
          'p_sort_order': o,
          'p_active': active,
          'p_id': current?['id'],
        });
      }
      messenger.showSnackBar(const SnackBar(content: Text('Enregistré.')));
      if (mounted) setState(() => _future = _load());
    } catch (e) {
      final t = e.toString();
      messenger.showSnackBar(SnackBar(
          content: Text(_errors.entries.where((x) => t.contains(x.key)).map((x) => x.value).firstOrNull ?? friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Rayons et catégories')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Rayon'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) return Center(child: Text(friendlyError(snap.error)));
          final types = snap.data ?? const [];
          return ListView(
            padding: const EdgeInsets.fromLTRB(8, 8, 8, 90),
            children: [
              const Padding(
                padding: EdgeInsets.all(8),
                child: Text(
                  'Les rayons apparaissent sur l’accueil, les catégories quand le vendeur '
                  'ajoute un produit. Masquer ne supprime rien.',
                  style: TextStyle(color: Colors.black54),
                ),
              ),
              for (final t in types)
                Card(
                  child: ExpansionTile(
                    title: Text('${t['name']}',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          color: t['is_active'] == false ? Colors.black38 : null,
                        )),
                    subtitle: Text('${countText((t['categories'] as List? ?? const []).length, 'catégorie(s)')}'
                        '${t['is_active'] == false ? ' · masqué' : ''}'),
                    trailing: IconButton(
                      tooltip: 'Modifier le rayon',
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () => _edit(type: t),
                    ),
                    children: [
                      for (final c in _maps(t['categories']))
                        ListTile(
                          dense: true,
                          title: Text('${c['name']}',
                              style: TextStyle(color: c['is_active'] == false ? Colors.black38 : null)),
                          subtitle: Text('${countText(c['products'], 'produit(s)')}${c['is_active'] == false ? ' · masquée' : ''}'),
                          trailing: const Icon(Icons.edit_outlined, size: 18),
                          onTap: () => _edit(category: c, typeId: '${t['id']}'),
                        ),
                      ListTile(
                        dense: true,
                        leading: const Icon(Icons.add),
                        title: const Text('Ajouter une catégorie'),
                        onTap: () => _edit(typeId: '${t['id']}'),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
