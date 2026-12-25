import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/seller_products_repository.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';

/// Vrai si la boutique est en vacances maintenant.
bool shopOnVacation(Map<String, dynamic>? shop, {DateTime? now}) {
  final until = DateTime.tryParse('${shop?['vacation_until'] ?? ''}');
  return until != null && until.isAfter(now ?? DateTime.now());
}

/// « jusqu'au 12/12 » pour la fiche produit et l'espace vendeur.
String vacationLabel(Map<String, dynamic>? shop) {
  final until = DateTime.tryParse('${shop?['vacation_until'] ?? ''}')?.toLocal();
  if (until == null) return '';
  String two(int n) => n.toString().padLeft(2, '0');
  return 'jusqu’au ${two(until.day)}/${two(until.month)}';
}

/// Vendeur → Mode vacances : la boutique reste visible mais n'accepte plus
/// de commandes jusqu'à la date choisie.
class SellerVacationPage extends ConsumerStatefulWidget {
  const SellerVacationPage({super.key});

  @override
  ConsumerState<SellerVacationPage> createState() => _SellerVacationPageState();
}

class _SellerVacationPageState extends ConsumerState<SellerVacationPage> {
  List<Map<String, dynamic>> _shops = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final shops = await SellerProductsRepository(client).shops();
      final ids = [for (final s in shops) '${s['id']}'];
      final extra = ids.isEmpty
          ? const []
          : await client.from('shops').select('id,vacation_until,vacation_message').inFilter('id', ids);
      final byId = {for (final e in extra) '${e['id']}': Map<String, dynamic>.from(e)};
      if (!mounted) return;
      setState(() {
        _shops = [for (final s in shops) {...s, ...?byId['${s['id']}']}];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  Future<void> _start(Map<String, dynamic> shop) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      helpText: 'Fermée jusqu’au',
      firstDate: now.add(const Duration(days: 1)),
      lastDate: now.add(const Duration(days: 89)),
      initialDate: now.add(const Duration(days: 7)),
    );
    if (date == null || !mounted) return;
    final message = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Message aux clients'),
        content: TextField(
          controller: message,
          maxLength: 200,
          decoration: const InputDecoration(hintText: 'Ex. : fermé pour inventaire, retour lundi'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Mettre en pause')),
        ],
      ),
    );
    final text = message.text.trim();
    message.dispose();
    if (ok != true) return;
    await _save(shop, DateTime(date.year, date.month, date.day, 23, 59), text);
  }

  Future<void> _save(Map<String, dynamic> shop, DateTime? until, String? message) async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await client.rpc('seller_set_shop_vacation', params: {
        'p_shop_id': shop['id'],
        'p_until': until?.toUtc().toIso8601String(),
        'p_message': message,
      });
      messenger.showSnackBar(SnackBar(
          content: Text(until == null ? 'Boutique rouverte.' : 'Boutique en pause.')));
      await _load();
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(friendlyError(e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Mode vacances')),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                const Text(
                  'Absent, en rupture ou en inventaire ? Mettez la boutique en pause : '
                  'vos produits restent visibles, mais personne ne peut commander '
                  'avant la date choisie. Les commandes déjà payées restent à traiter.',
                  style: TextStyle(color: Colors.black54),
                ),
                const SizedBox(height: 12),
                if (_shops.isEmpty) const Text('Aucune boutique.'),
                for (final s in _shops)
                  Card(
                    child: ListTile(
                      leading: Icon(
                        shopOnVacation(s) ? Icons.beach_access : Icons.storefront,
                        color: shopOnVacation(s) ? AppColors.warning : AppColors.green,
                      ),
                      title: Text('${s['name']}'),
                      subtitle: Text(shopOnVacation(s)
                          ? 'En pause ${vacationLabel(s)}'
                              '${(s['vacation_message'] ?? '').toString().isEmpty ? '' : '\n« ${s['vacation_message']} »'}'
                          : 'Ouverte : les clients peuvent commander'),
                      trailing: shopOnVacation(s)
                          ? TextButton(onPressed: () => _save(s, null, null), child: const Text('Rouvrir'))
                          : TextButton(onPressed: () => _start(s), child: const Text('Mettre en pause')),
                    ),
                  ),
              ],
            ),
    );
  }
}
