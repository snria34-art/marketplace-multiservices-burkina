import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../geo/geo_picker.dart';
import '../../geo/geo_repository.dart';

/// « Rue 12, Secteur 30, Ouagadougou » depuis une ligne de delivery_addresses.
String addressSummary(Map<String, dynamic> row) {
  final seen = <String>{};
  return [row['address_line'], row['sector'], row['city']]
      .map((v) => v?.toString().trim() ?? '')
      .where((v) => v.isNotEmpty && seen.add(v.toLowerCase()))
      .join(', ');
}

/// Mes adresses de livraison : ajouter, choisir l'adresse par défaut, supprimer.
class AddressesPage extends ConsumerStatefulWidget {
  const AddressesPage({super.key});

  @override
  ConsumerState<AddressesPage> createState() => _AddressesPageState();
}

class _AddressesPageState extends ConsumerState<AddressesPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(checkoutRepositoryProvider);
    if (repo == null) return const [];
    return repo.addresses();
  }

  void _reload() => setState(() => _future = _load());

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _makeDefault(Map<String, dynamic> row) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      await client
          .from('delivery_addresses')
          .update({'is_default': false}).eq('customer_id', client.auth.currentUser!.id);
      await client
          .from('delivery_addresses')
          .update({'is_default': true}).eq('id', row['id']);
      _say('Adresse par défaut mise à jour.');
    } catch (_) {
      _say('Action impossible. Réessayez.');
    }
    _reload();
  }

  Future<void> _delete(Map<String, dynamic> row) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Supprimer cette adresse ?'),
        content: Text(addressSummary(row)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Supprimer')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await ref
          .read(supabaseProvider)!
          .from('delivery_addresses')
          .delete()
          .eq('id', row['id']);
      _say('Adresse supprimée.');
    } catch (_) {
      _say('Suppression impossible : cette adresse sert peut-être à une commande en cours.');
    }
    _reload();
  }

  Future<void> _add() async {
    final label = TextEditingController();
    final name = TextEditingController();
    final phone = TextEditingController();
    final line = TextEditingController();
    final city = TextEditingController();
    GeoSelection? geo;
    String? error;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Nouvelle adresse'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: label, decoration: const InputDecoration(labelText: 'Nom (Maison, Bureau…)')),
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom du destinataire')),
                TextField(controller: phone, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone')),
                TextField(controller: line, decoration: const InputDecoration(labelText: 'Adresse précise (rue, repère)')),
                GeoPicker(onChanged: (v) => setD(() => geo = v)),
                if (geo == null)
                  TextField(
                    controller: city,
                    decoration: const InputDecoration(labelText: 'Ville (si absente de la liste)'),
                  ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!, style: const TextStyle(color: Color(0xFFE5322D))),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                if (name.text.trim().length < 2 ||
                    line.text.trim().isEmpty ||
                    (geo == null && city.text.trim().isEmpty)) {
                  setD(() => error = 'Destinataire, adresse et ville sont obligatoires.');
                  return;
                }
                Navigator.pop(d, true);
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    final values = [label.text, name.text, phone.text, line.text, city.text];
    for (final c in [label, name, phone, line, city]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    try {
      await ref.read(checkoutRepositoryProvider)!.createAddress(
            label: values[0].trim().isEmpty ? null : values[0].trim(),
            recipientName: values[1].trim(),
            phone: values[2].trim().isEmpty ? null : values[2].trim(),
            addressLine: values[3].trim(),
            city: geo?.commune.name ?? values[4].trim(),
            region: geo?.region.name,
            province: geo?.province.name,
            sector: geo?.sector?.name,
          );
      _say('Adresse ajoutée.');
    } catch (_) {
      _say('Ajout impossible. Réessayez.');
    }
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mes adresses')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _add,
        icon: const Icon(Icons.add_location_alt_outlined),
        label: const Text('Ajouter'),
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: _reload,
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final rows = snap.data ?? const [];
          if (rows.isEmpty) {
            return const Center(child: Text('Aucune adresse enregistrée.'));
          }
          return ListView.builder(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
            itemCount: rows.length,
            itemBuilder: (_, i) {
              final a = rows[i];
              final isDefault = a['is_default'] == true;
              return Card(
                child: ListTile(
                  leading: Icon(isDefault ? Icons.home : Icons.place_outlined),
                  title: Text(
                    '${a['label'] ?? 'Adresse'}${isDefault ? ' · par défaut' : ''}',
                  ),
                  subtitle: Text('${a['recipient_name']}\n${addressSummary(a)}'),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) => v == 'default' ? _makeDefault(a) : _delete(a),
                    itemBuilder: (_) => [
                      if (!isDefault)
                        const PopupMenuItem(value: 'default', child: Text('Mettre par défaut')),
                      const PopupMenuItem(value: 'delete', child: Text('Supprimer')),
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
