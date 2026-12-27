import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/format/error_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/providers/repository_providers.dart';
import '../../geo/geo_picker.dart';
import '../../geo/geo_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/media/safe_media_picker.dart';

/// « Rue 12, Secteur 30, Ouagadougou » depuis une ligne de delivery_addresses.
String addressSummary(Map<String, dynamic> row) {
  final seen = <String>{};
  return [row['address_line'], row['sector'], row['city']]
      .map((v) => v?.toString().trim() ?? '')
      .where((v) => v.isNotEmpty && seen.add(v.toLowerCase()))
      .join(', ');
}

/// Nombre maximum de photos par adresse.
const maxAddressPhotos = 3;

/// Liste propre des chemins de photos d'une adresse.
List<String> addressPhotoPaths(Map<String, dynamic> row) {
  final raw = row['photo_paths'];
  if (raw is! List) return const [];
  return raw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList();
}

/// Chemin de stockage : le premier dossier est toujours le client.
String addressPhotoStoragePath(
  String userId,
  String addressId,
  int micros,
  String extension,
) =>
    '$userId/$addressId-$micros.$extension';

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

  void _reload() {
    if (!mounted) return;
    setState(() => _future = _load());
  }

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
      final client = ref.read(supabaseProvider)!;
      await client.from('delivery_addresses').delete().eq('id', row['id']);
      final photos = addressPhotoPaths(row);
      if (photos.isNotEmpty) {
        try {
          await client.storage.from('address-media').remove(photos);
        } catch (_) {}
      }
      _say('Adresse supprimée.');
    } catch (_) {
      _say('Suppression impossible : cette adresse sert peut-être à une commande en cours.');
    }
    _reload();
  }

  /// Modifier le nom, le destinataire, le téléphone ou l'adresse précise.
  /// (Pour changer de ville ou de secteur : ajouter une nouvelle adresse.)
  Future<void> _edit(Map<String, dynamic> row) async {
    final label = TextEditingController(text: row['label']?.toString() ?? '');
    final name = TextEditingController(text: row['recipient_name']?.toString() ?? '');
    final phone = TextEditingController(text: row['phone']?.toString() ?? '');
    final line = TextEditingController(text: row['address_line']?.toString() ?? '');
    String? error;
    String? phoneError;
    var saving = false;
    // Enregistré depuis la fenêtre : en cas d'échec elle reste ouverte avec
    // ce qui a été tapé.
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setD) => AlertDialog(
          title: const Text('Modifier l’adresse'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: label, decoration: const InputDecoration(labelText: 'Nom (Maison, Bureau…)')),
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Nom du destinataire')),
                TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: 'Téléphone', errorText: phoneError),
                ),
                TextField(controller: line, decoration: const InputDecoration(labelText: 'Adresse précise (rue, repère)')),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!, style: const TextStyle(color: AppColors.red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(d, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final cleanPhone = normalizeBurkinaPhone(phone.text);
                      final missing =
                          name.text.trim().length < 2 || line.text.trim().isEmpty;
                      if (missing || cleanPhone == null) {
                        setD(() {
                          phoneError = cleanPhone == null ? phoneHelpText : null;
                          error = missing
                              ? 'Destinataire, téléphone et adresse sont obligatoires.'
                              : null;
                        });
                        return;
                      }
                      setD(() {
                        saving = true;
                        error = null;
                        phoneError = null;
                      });
                      try {
                        final saved = await ref
                            .read(supabaseProvider)!
                            .from('delivery_addresses')
                            .update({
                              'label': label.text.trim().isEmpty ? null : label.text.trim(),
                              'recipient_name': name.text.trim(),
                              'phone': cleanPhone,
                              'address_line': line.text.trim(),
                            })
                            .eq('id', row['id'])
                            .select('id');
                        if (saved.isEmpty) {
                          throw StateError('Reconnectez-vous puis réessayez.');
                        }
                        if (d.mounted) Navigator.pop(d, true);
                      } catch (e) {
                        if (!d.mounted) return;
                        setD(() {
                          saving = false;
                          error = 'Modification impossible. ${friendlyError(e)}';
                        });
                      }
                    },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    for (final c in [label, name, phone, line]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    _say('Adresse modifiée.');
    _reload();
  }

  Future<void> _add() async {
    final label = TextEditingController();
    final name = TextEditingController();
    final phone = TextEditingController();
    final line = TextEditingController();
    final city = TextEditingController();
    final quartier = TextEditingController();
    GeoSelection? geo;
    String? error;
    String? phoneError;
    var saving = false;
    // Enregistré depuis la fenêtre : en cas d'échec elle reste ouverte avec
    // ce qui a été tapé.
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
                TextField(
                  controller: phone,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(labelText: 'Téléphone', errorText: phoneError),
                ),
                TextField(controller: line, decoration: const InputDecoration(labelText: 'Adresse précise (rue, repère)')),
                GeoPicker(onChanged: (v) => setD(() => geo = v)),
                if (geo == null)
                  TextField(
                    controller: city,
                    decoration: const InputDecoration(labelText: 'Ville (si absente de la liste)'),
                  ),
                if (geo != null && geo!.sector == null)
                  TextField(
                    controller: quartier,
                    decoration: const InputDecoration(labelText: 'Quartier ou village (facultatif)'),
                  ),
                if (error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(error!, style: const TextStyle(color: AppColors.red)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(d, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: saving
                  ? null
                  : () async {
                      final cleanPhone = normalizeBurkinaPhone(phone.text);
                      final missing = name.text.trim().length < 2 ||
                          line.text.trim().isEmpty ||
                          (geo == null && city.text.trim().isEmpty);
                      if (missing || cleanPhone == null) {
                        setD(() {
                          phoneError = cleanPhone == null ? phoneHelpText : null;
                          error = missing
                              ? 'Destinataire, téléphone, adresse et ville sont obligatoires.'
                              : null;
                        });
                        return;
                      }
                      final repo = ref.read(checkoutRepositoryProvider);
                      if (repo == null) return;
                      setD(() {
                        saving = true;
                        error = null;
                        phoneError = null;
                      });
                      try {
                        await repo.createAddress(
                          label: label.text.trim().isEmpty ? null : label.text.trim(),
                          recipientName: name.text.trim(),
                          phone: cleanPhone,
                          addressLine: line.text.trim(),
                          city: geo?.commune.name ?? city.text.trim(),
                          region: geo?.region.name,
                          province: geo?.province.name,
                          sector: geo?.sector?.name ??
                              (quartier.text.trim().isEmpty ? null : quartier.text.trim()),
                        );
                        if (d.mounted) Navigator.pop(d, true);
                      } catch (e) {
                        if (!d.mounted) return;
                        setD(() {
                          saving = false;
                          error = 'Ajout impossible. ${friendlyError(e)}';
                        });
                      }
                    },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    for (final c in [label, name, phone, line, city, quartier]) {
      c.dispose();
    }
    if (ok != true || !mounted) return;
    _say('Adresse ajoutée.');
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
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${a['recipient_name']}\n${addressSummary(a)}'),
                      _AddressPhotos(
                        key: ValueKey('photos-${a['id']}'),
                        address: a,
                        onChanged: _reload,
                      ),
                    ],
                  ),
                  isThreeLine: true,
                  trailing: PopupMenuButton<String>(
                    onSelected: (v) => switch (v) {
                      'default' => _makeDefault(a),
                      'edit' => _edit(a),
                      _ => _delete(a),
                    },
                    itemBuilder: (_) => [
                      const PopupMenuItem(value: 'edit', child: Text('Modifier')),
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

/// Photos d'une adresse (repères, portail…), ajoutées après l'adresse.
class _AddressPhotos extends ConsumerStatefulWidget {
  const _AddressPhotos({super.key, required this.address, required this.onChanged});

  final Map<String, dynamic> address;
  final VoidCallback onChanged;

  @override
  ConsumerState<_AddressPhotos> createState() => _AddressPhotosState();
}

class _AddressPhotosState extends ConsumerState<_AddressPhotos> {
  bool _busy = false;
  late final Future<List<String>> _urls = _signed();

  Future<List<String>> _signed() async {
    final paths = addressPhotoPaths(widget.address);
    final client = ref.read(supabaseProvider);
    if (paths.isEmpty || client == null) return const [];
    final bucket = client.storage.from('address-media');
    final urls = <String>[];
    for (final path in paths) {
      try {
        urls.add(await bucket.createSignedUrl(path, 3600));
      } catch (_) {}
    }
    return urls;
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _save(List<String> paths) async {
    await ref
        .read(supabaseProvider)!
        .from('delivery_addresses')
        .update({'photo_paths': paths}).eq('id', widget.address['id']);
  }

  Future<void> _add() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return;
    final paths = addressPhotoPaths(widget.address);
    if (paths.length >= maxAddressPhotos) {
      _say('Maximum $maxAddressPhotos photos par adresse.');
      return;
    }
    final file = await pickImageSafely(
      source: ImageSource.gallery,
      maxWidth: 1600,
      imageQuality: 80,
    );
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final lower = file.name.toLowerCase();
      final ext = lower.endsWith('.png') ? 'png' : lower.endsWith('.webp') ? 'webp' : 'jpg';
      final mime = ext == 'jpg' ? 'image/jpeg' : 'image/$ext';
      final path = addressPhotoStoragePath(
        user.id,
        widget.address['id'].toString(),
        DateTime.now().microsecondsSinceEpoch,
        ext,
      );
      await client.storage.from('address-media').uploadBinary(
            path,
            await file.readAsBytes(),
            fileOptions: FileOptions(contentType: mime, upsert: false),
          );
      await _save([...paths, path]);
      _say('Photo ajoutée.');
      widget.onChanged();
    } catch (_) {
      _say('Photo non ajoutée. Vérifiez le format (JPG, PNG) et réessayez.');
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _remove(int index) async {
    final paths = addressPhotoPaths(widget.address);
    if (index >= paths.length) return;
    setState(() => _busy = true);
    try {
      final removed = paths[index];
      await _save([...paths]..removeAt(index));
      await ref.read(supabaseProvider)!.storage.from('address-media').remove([removed]);
      widget.onChanged();
    } catch (_) {
      _say('Suppression impossible. Réessayez.');
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final count = addressPhotoPaths(widget.address).length;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: FutureBuilder<List<String>>(
        future: _urls,
        builder: (context, snap) {
          final urls = snap.data ?? const <String>[];
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (var i = 0; i < urls.length; i++)
                GestureDetector(
                  onLongPress: _busy ? null : () => _remove(i),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.network(urls[i], width: 64, height: 64, fit: BoxFit.cover, cacheWidth: 256),
                  ),
                ),
              if (count < maxAddressPhotos)
                OutlinedButton.icon(
                  onPressed: _busy ? null : _add,
                  icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                  label: Text(count == 0 ? 'Ajouter une photo' : 'Ajouter'),
                ),
              if (urls.isNotEmpty)
                const Text('Appui long pour supprimer', style: TextStyle(fontSize: 11)),
            ],
          );
        },
      ),
    );
  }
}
