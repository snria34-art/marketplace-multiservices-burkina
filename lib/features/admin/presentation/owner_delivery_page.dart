import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import 'admin_app_status_page.dart' show appStatusErrorLabel;
import 'delivery_fee_mode.dart';

/// Résumé lisible d'une règle de prix de livraison.
String deliveryRuleSummary(Map<String, dynamic> r) {
  num n(String k) => (r[k] as num?) ?? 0;
  final min = n('min_distance_km');
  final max = r['max_distance_km'] as num?;
  final range = max == null ? 'à partir de $min km' : 'de $min à $max km';
  final parts = <String>['${n('base_fee').round()} FCFA de base'];
  if (n('per_km_fee') > 0) parts.add('+ ${n('per_km_fee').round()} FCFA/km');
  if (n('per_stop_fee') > 0) {
    parts.add('+ ${n('per_stop_fee').round()} FCFA par boutique en plus');
  }
  return '$range : ${parts.join(' ')}';
}

String deliveryErrorLabel(Object e) {
  final t = e.toString();
  if (t.contains('owner_only')) return 'Réservé au propriétaire.';
  if (t.contains('name_required')) return 'Donnez un nom à la règle.';
  if (t.contains('distance_invalid')) return 'Distances invalides : le maximum doit dépasser le minimum.';
  if (t.contains('fee_invalid')) return 'Les montants ne peuvent pas être négatifs.';
  return appStatusErrorLabel(e);
}

/// Le propriétaire fixe les prix de livraison et peut les désactiver.
class OwnerDeliveryPage extends ConsumerStatefulWidget {
  const OwnerDeliveryPage({super.key});

  @override
  ConsumerState<OwnerDeliveryPage> createState() => _OwnerDeliveryPageState();
}

class _OwnerDeliveryPageState extends ConsumerState<OwnerDeliveryPage> {
  String _mode = 'FREE';
  List<Map<String, dynamic>> _rules = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _say(String t) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final r = await client.rpc('owner_delivery_settings');
      if (r is Map) {
        _mode = (r['mode'] ?? 'FREE').toString();
        final l = r['rules'];
        _rules = [for (final x in (l is List ? l : const [])) if (x is Map) Map<String, dynamic>.from(x)];
      }
    } catch (e) {
      _say(deliveryErrorLabel(e));
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _run(Future<dynamic> Function() f, String ok) async {
    try {
      await f();
      _say(ok);
    } catch (e) {
      _say(deliveryErrorLabel(e));
    }
    _load();
  }

  Future<void> _setMode(String mode) => _run(
        () => ref.read(supabaseProvider)!.rpc('owner_set_delivery_fee_mode',
            params: {'p_mode': mode}),
        'Réglé : ${deliveryFeeModeTitle(mode).toLowerCase()}.',
      );

  Future<void> _edit([Map<String, dynamic>? rule]) async {
    final name = TextEditingController(text: (rule?['name'] ?? '').toString());
    String v(String k, String d) => (rule?[k] ?? d).toString();
    final min = TextEditingController(text: v('min_distance_km', '0'));
    final max = TextEditingController(text: rule?['max_distance_km']?.toString() ?? '');
    final base = TextEditingController(text: v('base_fee', '0'));
    final perKm = TextEditingController(text: v('per_km_fee', '0'));
    final perStop = TextEditingController(text: v('per_stop_fee', '0'));
    Widget field(String label, TextEditingController c, {bool text = false}) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TextField(
            controller: c,
            keyboardType: text ? TextInputType.text : const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: label),
          ),
        );
    final go = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(rule == null ? 'Nouvelle règle' : 'Modifier la règle'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            field('Nom', name, text: true),
            field('Distance minimale (km)', min),
            field('Distance maximale (km, vide = sans limite)', max),
            field('Frais de base (FCFA)', base),
            field('Frais par km (FCFA)', perKm),
            field('Frais par boutique en plus (FCFA)', perStop),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (go != true) return;
    num? p(TextEditingController c) => num.tryParse(c.text.trim().replaceAll(',', '.'));
    await _run(
      () => ref.read(supabaseProvider)!.rpc('owner_save_delivery_rule', params: {
        'p_id': rule?['id'],
        'p_name': name.text.trim(),
        'p_min': p(min),
        'p_max': p(max),
        'p_base': p(base) ?? 0,
        'p_per_km': p(perKm) ?? 0,
        'p_per_stop': p(perStop) ?? 0,
        'p_active': rule?['active'] ?? true,
      }),
      'Règle enregistrée.',
    );
  }

  Future<void> _delete(Map<String, dynamic> r) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Supprimer cette règle ?'),
        content: Text((r['name'] ?? '').toString()),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (yes != true) return;
    await _run(
      () => ref.read(supabaseProvider)!.rpc('owner_delete_delivery_rule', params: {'p_id': r['id']}),
      'Règle supprimée.',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Prix de livraison')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _edit,
        icon: const Icon(Icons.add),
        label: const Text('Nouvelle règle'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                Card(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Padding(
                        padding: EdgeInsets.fromLTRB(16, 12, 16, 0),
                        child: Text('Qui paie la livraison ?',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      RadioGroup<String>(
                        groupValue: _mode,
                        onChanged: (v) {
                          if (v != null && v != _mode) _setMode(v);
                        },
                        child: Column(
                          children: [
                            for (final m in deliveryFeeModes)
                              RadioListTile<String>(
                                value: m,
                                title: Text(deliveryFeeModeTitle(m)),
                                subtitle: Text(deliveryFeeModeDetail(m)),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (!_rules.any((r) => r['active'] == true))
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.warning_amber),
                      title: Text(_mode == 'RULES'
                          ? 'Aucune règle active : les commandes seront bloquées.'
                          : 'Aucune règle active : le livreur gagnera 0 FCFA par course.'),
                    ),
                  ),
                for (final r in _rules)
                  Card(
                    child: ListTile(
                      title: Text((r['name'] ?? '').toString()),
                      subtitle: Text(deliveryRuleSummary(r)),
                      onTap: () => _edit(r),
                      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                        Switch(
                          value: r['active'] == true,
                          onChanged: (v) => _run(
                            () => ref.read(supabaseProvider)!.rpc('owner_set_delivery_rule_active',
                                params: {'p_id': r['id'], 'p_active': v}),
                            v ? 'Règle activée.' : 'Règle désactivée.',
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _delete(r),
                        ),
                      ]),
                    ),
                  ),
              ],
            ),
    );
  }
}
