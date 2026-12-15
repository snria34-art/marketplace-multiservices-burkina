import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';

/// Niveaux de sanction acceptés par la base (`owner_sanction_seller`).
const sanctionLevels = <String, String>{
  'WARNING': 'Avertissement',
  'SUSPENSION_7D': 'Suspension de 7 jours',
  'SUSPENSION_30D': 'Suspension de 30 jours',
  'BAN': 'Fermeture du compte',
};

/// Sanctions vendeurs, réservées au propriétaire. Chaque sanction est tracée
/// dans le dossier du vendeur.
class OwnerSanctionsPage extends ConsumerStatefulWidget {
  const OwnerSanctionsPage({super.key});

  @override
  ConsumerState<OwnerSanctionsPage> createState() => _OwnerSanctionsPageState();
}

class _OwnerSanctionsPageState extends ConsumerState<OwnerSanctionsPage> {
  late final Future<List<Map<String, dynamic>>> _shops = _loadShops();

  Future<List<Map<String, dynamic>>> _loadShops() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client
        .from('shops')
        .select('id, name, seller_id, status')
        .eq('status', 'ACTIVE')
        .order('name', ascending: true);
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }

  Future<void> _sanction(Map<String, dynamic> shop) async {
    final name = shop['name']?.toString() ?? 'Boutique';
    final result = await showDialog<(String, String)>(
      context: context,
      builder: (_) => _SanctionDialog(shopName: name),
    );
    if (!mounted || result == null) return;
    final ok = await confirmWithPersonalCode(
      context,
      ref,
      reason: 'Sanctionner « $name » : ${sanctionLevels[result.$1]}',
    );
    if (!mounted || !ok) return;
    try {
      await ref.read(supabaseProvider)!.rpc('owner_sanction_seller', params: {
        'p_seller': shop['seller_id'],
        'p_level': result.$1,
        'p_reason': result.$2,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Sanction enregistrée : ${sanctionLevels[result.$1]}.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Sanction impossible : $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Sanctions vendeurs')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _shops,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Chargement impossible : ${snapshot.error}'));
          }
          final shops = snapshot.data ?? const <Map<String, dynamic>>[];
          if (shops.isEmpty) {
            return const Center(child: Text('Aucune boutique active.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: shops.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (_, index) {
              final shop = shops[index];
              return ListTile(
                title: Text(shop['name']?.toString() ?? 'Boutique'),
                subtitle: const Text('Boutique active'),
                trailing: TextButton(
                  onPressed: () => _sanction(shop),
                  child: const Text('Sanctionner'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

class _SanctionDialog extends StatefulWidget {
  const _SanctionDialog({required this.shopName});

  final String shopName;

  @override
  State<_SanctionDialog> createState() => _SanctionDialogState();
}

class _SanctionDialogState extends State<_SanctionDialog> {
  String _level = 'WARNING';
  final _reason = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  void _save() {
    if (_reason.text.trim().length < 5) {
      setState(() => _error = 'Indiquez le motif (5 caractères minimum).');
      return;
    }
    Navigator.pop(context, (_level, _reason.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Sanction : ${widget.shopName}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in sanctionLevels.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _level == entry.key,
                  onSelected: (_) => setState(() => _level = entry.key),
                ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            decoration: InputDecoration(labelText: 'Motif', errorText: _error),
          ),
          const SizedBox(height: 8),
          const Text(
            'Le vendeur voit cette sanction dans son dossier.',
            style: TextStyle(fontSize: 12),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(onPressed: _save, child: const Text('Sanctionner')),
      ],
    );
  }
}
