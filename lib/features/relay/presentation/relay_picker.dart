import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/status/feature_flags.dart';
import 'relay_pages.dart' show relayErrorLabel;

/// Carte « Retirer en point relais » sur le détail d'une commande.
/// N'apparaît que si le propriétaire a activé les points relais.
class RelayPickerCard extends ConsumerWidget {
  const RelayPickerCard({super.key, required this.orderId});

  final String orderId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(featureFlagsProvider).asData?.value ?? FeatureFlags.allOn;
    if (!flags.flags.containsKey('pickup_points') || !flags.isOn('pickup_points')) {
      return const SizedBox.shrink();
    }
    return Card(
      child: ListTile(
        leading: const Icon(Icons.storefront_outlined),
        title: const Text('Retirer en point relais'),
        subtitle: const Text('Choisissez un commerce près de chez vous au lieu de la livraison à domicile.'),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _choose(context, ref),
      ),
    );
  }

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    List<Map<String, dynamic>> points;
    try {
      final r = await client.rpc('list_pickup_points');
      points = [for (final x in (r is List ? r : const [])) if (x is Map) Map<String, dynamic>.from(x)];
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(relayErrorLabel(e))));
      return;
    }
    if (!context.mounted) return;
    final chosen = await showModalBottomSheet<String?>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Points relais', style: TextStyle(fontWeight: FontWeight.w700))),
            if (points.isEmpty) const ListTile(title: Text('Aucun point relais pour le moment.')),
            for (final p in points)
              ListTile(
                leading: const Icon(Icons.storefront_outlined),
                title: Text('${p['name']}'),
                subtitle: Text('${p['city'] ?? ''} ${p['address'] ?? ''}\n${p['opening_hours'] ?? ''}'.trim()),
                onTap: () => Navigator.pop(ctx, p['id'].toString()),
              ),
            ListTile(
              leading: const Icon(Icons.home_outlined),
              title: const Text('Livraison à domicile'),
              onTap: () => Navigator.pop(ctx, ''),
            ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    try {
      final n = await client.rpc('set_order_pickup_point', params: {
        'p_order_id': orderId,
        'p_pickup_point_id': chosen.isEmpty ? null : chosen,
      });
      messenger.showSnackBar(SnackBar(
        content: Text((n is num && n > 0)
            ? (chosen.isEmpty ? 'Livraison à domicile rétablie.' : 'Point relais choisi.')
            : 'Trop tard : un livreur a déjà pris le colis.'),
      ));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(relayErrorLabel(e))));
    }
  }
}
