import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/theme/app_colors.dart';

/// Colis prêts à remettre au livreur, avec leur code de retrait.
/// Le livreur saisit ce code à l'enlèvement : ne le donnez qu'en main propre.
class ReadyPackagesCard extends ConsumerStatefulWidget {
  const ReadyPackagesCard({super.key});

  @override
  ConsumerState<ReadyPackagesCard> createState() => _ReadyPackagesCardState();
}

class _ReadyPackagesCardState extends ConsumerState<ReadyPackagesCard> {
  late Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    try {
      final rows = await client.rpc('seller_ready_packages');
      if (rows is! List) return const [];
      return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
    } catch (_) {
      return const [];
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        final rows = snapshot.data ?? const <Map<String, dynamic>>[];
        if (rows.isEmpty) return const SizedBox.shrink();
        return Card(
          color: AppColors.yellowSoft,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.local_shipping_outlined),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Colis prêts pour le livreur',
                        style: TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    IconButton(
                      onPressed: () => setState(() => _future = _load()),
                      icon: const Icon(Icons.refresh, size: 20),
                    ),
                  ],
                ),
                const Text(
                  'Donnez le code au livreur uniquement quand il récupère le colis.',
                  style: TextStyle(fontSize: 12),
                ),
                const Divider(),
                for (final r in rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text('Commande ${r['order_ref']} • ${r['shop_name'] ?? ''}'),
                    subtitle: Text(
                      r['courier_assigned'] == true
                          ? 'Livreur en route'
                          : 'En attente d’un livreur',
                    ),
                    trailing: Text(
                      r['pickup_code']?.toString() ?? '—',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 3,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
