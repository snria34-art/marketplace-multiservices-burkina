import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';

/// Photos de l'adresse du client (repères), visibles seulement pour la course en cours.
class AddressPhotosButton extends ConsumerWidget {
  const AddressPhotosButton({super.key, required this.packageId});

  final String packageId;

  Future<void> _open(BuildContext context, WidgetRef ref) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final raw = await client.rpc('courier_package_address_photos',
          params: {'p_package_id': packageId});
      final paths = raw is List ? raw.map((e) => e.toString()).toList() : <String>[];
      if (paths.isEmpty) {
        messenger.showSnackBar(
          const SnackBar(content: Text('Le client n’a pas ajouté de photo pour cette adresse.')),
        );
        return;
      }
      final bucket = client.storage.from('address-media');
      final urls = <String>[];
      for (final path in paths) {
        try {
          urls.add(await bucket.createSignedUrl(path, 1800));
        } catch (_) {}
      }
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Photos de l’adresse'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final url in urls)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Image.network(url, fit: BoxFit.contain),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer')),
          ],
        ),
      );
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Photos indisponibles pour le moment.')),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TextButton.icon(
      onPressed: () => _open(context, ref),
      icon: const Icon(Icons.photo_library_outlined),
      label: const Text('Photos de l’adresse'),
    );
  }
}
