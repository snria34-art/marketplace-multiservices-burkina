import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/providers/repository_providers.dart';
import '../../../../core/theme/app_colors.dart';

/// Colis non livrés que le livreur a rapportés : la boutique confirme les avoir reçus.
class ReturnedPackagesCard extends ConsumerStatefulWidget {
  const ReturnedPackagesCard({super.key});

  @override
  ConsumerState<ReturnedPackagesCard> createState() => _ReturnedPackagesCardState();
}

class _ReturnedPackagesCardState extends ConsumerState<ReturnedPackagesCard> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  String? _busyId;

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    try {
      final rows = await client.rpc('seller_returned_packages');
      if (rows is! List) return const [];
      return rows.map((r) => Map<String, dynamic>.from(r as Map)).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> _confirm(Map<String, dynamic> row) async {
    final client = ref.read(supabaseProvider);
    final id = row['package_id']?.toString();
    if (client == null || id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Colis bien reçu ?'),
        content: Text('Confirmez avoir récupéré le colis de la commande ${row['order_ref'] ?? ''}. '
            'Le livreur et l’équipe seront prévenus.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reçu')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busyId = id);
    try {
      await client.rpc('seller_confirm_package_returned', params: {'p_package_id': id});
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Retour confirmé.')));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Confirmation impossible pour le moment.')));
    } finally {
      if (mounted) {
        setState(() {
          _busyId = null;
          _future = _load();
        });
      }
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
          color: AppColors.dangerSoft,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Colis rapportés par le livreur',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                const Text('Vérifiez le colis, puis confirmez l’avoir reçu.',
                    style: TextStyle(fontSize: 12.5)),
                for (final r in rows)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('Commande ${r['order_ref'] ?? ''}'),
                    subtitle: Text('${r['shop_name'] ?? ''}'
                        '${r['courier_name'] == null ? '' : ' · rapporté par ${r['courier_name']}'}'),
                    trailing: _busyId == r['package_id']?.toString()
                        ? const SizedBox(
                            width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                        : FilledButton(
                            onPressed: _busyId == null ? () => _confirm(r) : null,
                            child: const Text('Reçu'),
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
