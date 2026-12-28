// ignore_for_file: use_build_context_synchronously  (le helper _say vérifie context.mounted)
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/status/feature_flags.dart';

/// Prix de revente conseillé : prix du fournisseur + marge du revendeur.
num resalePrice(num supplierPrice, num margin) => supplierPrice + margin;

String resellerErrorLabel(Object e) {
  final t = e.toString();
  if (t.contains('feature_disabled')) return 'Cette fonction n’est pas disponible pour le moment.';
  if (t.contains('margin_invalid')) return 'La marge ne peut pas être négative.';
  if (t.contains('product_not_available')) return 'Ce produit n’est pas disponible pour la revente.';
  return 'Une erreur est survenue. Réessayez.';
}

void _say(BuildContext c, String t) {
  if (c.mounted) ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(t)));
}

Future<num?> _askMargin(BuildContext context, {num? initial}) async {
  final c = TextEditingController(text: initial?.toString() ?? '');
  final go = await showDialog<bool>(
    context: context,
    builder: (d) => AlertDialog(
      title: const Text('Ma marge'),
      content: TextField(
        controller: c,
        keyboardType: TextInputType.number,
        decoration: const InputDecoration(labelText: 'Marge par unité (FCFA)'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
        FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Enregistrer')),
      ],
    ),
  );
  if (go != true) return null;
  return num.tryParse(c.text.trim().replaceAll(',', '.'));
}

/// Bouton « Ajouter à ma sélection de revendeur » sur la fiche produit.
class ResellerPickCard extends ConsumerWidget {
  const ResellerPickCard({super.key, required this.productId, required this.price});
  final String productId;
  final num? price;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;
    if (!flags.isOn('resellers') || price == null) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(top: 8),
      color: Colors.white,
      child: ListTile(
        leading: const Icon(Icons.sell_outlined),
        title: const Text('Revendre ce produit'),
        subtitle: const Text('Ajoutez-le à votre sélection et fixez votre marge.'),
        trailing: OutlinedButton(
          onPressed: () async {
            final margin = await _askMargin(context);
            if (margin == null || !context.mounted) return;
            try {
              await ref.read(supabaseProvider)!.rpc('reseller_save_pick',
                  params: {'p_product_id': productId, 'p_margin': margin});
              _say(context, 'Ajouté à votre sélection : prix de revente ${resalePrice(price!, margin).round()} FCFA.');
            } catch (e) {
              _say(context, resellerErrorLabel(e));
            }
          },
          child: const Text('Ajouter'),
        ),
      ),
    );
  }
}

/// Ma sélection de revendeur : produits choisis et marges.
class ResellerPage extends ConsumerStatefulWidget {
  const ResellerPage({super.key});

  @override
  ConsumerState<ResellerPage> createState() => _ResellerPageState();
}

class _ResellerPageState extends ConsumerState<ResellerPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final r = await client.rpc('my_reseller_picks');
    return [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];
  }

  void _reload() => setState(() => _future = _load());

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Ma sélection de revendeur')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          final list = snap.data ?? const [];
          if (list.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Ouvrez un produit et touchez « Revendre ce produit » pour le choisir.',
                    textAlign: TextAlign.center),
              ),
            );
          }
          return ListView(padding: const EdgeInsets.all(12), children: [
            for (final p in list)
              Card(
                child: ListTile(
                  title: Text('${p['name']}'),
                  subtitle: Text(
                    '${p['shop_name']}\nPrix fournisseur ${fcfaText(p['wholesale_price'])} + marge '
                    '${fcfaText(p['margin'])} = ${fcfaText(p['resale_price'])}'
                    '${p['available'] == true ? '' : '\nProduit indisponible'}',
                  ),
                  isThreeLine: true,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      icon: const Icon(Icons.edit_outlined),
                      onPressed: () async {
                        final m = await _askMargin(context, initial: p['margin'] as num);
                        if (m == null) return;
                        try {
                          await ref.read(supabaseProvider)!.rpc('reseller_save_pick',
                              params: {'p_product_id': p['product_id'], 'p_margin': m});
                        } catch (e) {
                          if (context.mounted) _say(context, resellerErrorLabel(e));
                        }
                        _reload();
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        await ref.read(supabaseProvider)!.rpc('reseller_remove_pick',
                            params: {'p_product_id': p['product_id']});
                        _reload();
                      },
                    ),
                  ]),
                ),
              ),
          ]);
        },
      ),
    );
  }
}
