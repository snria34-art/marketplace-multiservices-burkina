import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';

/// Affectation des colis prêts aux livreurs.
class AdminDispatchPage extends ConsumerStatefulWidget {
  const AdminDispatchPage({super.key});

  @override
  ConsumerState<AdminDispatchPage> createState() => _AdminDispatchPageState();
}

class _AdminDispatchPageState extends ConsumerState<AdminDispatchPage> {
  late Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _future = _load();

  Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return (const <Map<String, dynamic>>[], const <Map<String, dynamic>>[]);
    List<Map<String, dynamic>> maps(dynamic raw) => raw is List
        ? raw.map((r) => Map<String, dynamic>.from(r as Map)).toList()
        : const [];
    final results = await Future.wait([
      client.rpc('admin_unassigned_packages'),
      client.rpc('admin_list_couriers'),
    ]);
    return (maps(results[0]), maps(results[1]));
  }

  Future<void> _assign(Map<String, dynamic> pkg, List<Map<String, dynamic>> couriers) async {
    final courier = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      builder: (_) => ListView(
        children: [
          const ListTile(
            title: Text('Choisir un livreur', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
          for (final c in couriers)
            ListTile(
              leading: const Icon(Icons.delivery_dining),
              title: Text(c['display_name']?.toString() ?? 'Livreur'),
              subtitle: Text('${c['phone'] ?? ''} • ${c['active_missions']} mission(s) en cours'),
              onTap: () => Navigator.pop(context, c),
            ),
        ],
      ),
    );
    if (!mounted || courier == null) return;
    try {
      await ref.read(supabaseProvider)!.rpc('admin_dispatch_package', params: {
        'p_package_id': pkg['package_id'],
        'p_courier_id': courier['courier_id'],
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Colis confié à ${courier['display_name']}.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Affectation impossible : $error')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Affectation des livreurs'),
        actions: [
          IconButton(
            tooltip: 'Entreprises de livraison',
            onPressed: () => context.push('/admin/entreprises-livraison'),
            icon: const Icon(Icons.business_outlined),
          ),
          IconButton(
            tooltip: 'Livraisons impossibles',
            onPressed: () => context.push('/admin/livraisons-impossibles'),
            icon: const Icon(Icons.report_problem_outlined),
          ),
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Chargement impossible : ${snapshot.error}'));
          }
          final (packages, couriers) = snapshot.data!;
          if (packages.isEmpty) {
            return const Center(child: Text('Aucun colis en attente de livreur.'));
          }
          return ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: packages.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final p = packages[i];
              return Card(
                child: ListTile(
                  leading: const Icon(Icons.inventory_2_outlined),
                  title: Text('Commande ${p['order_ref']} • ${p['shop_name'] ?? ''}'),
                  subtitle: Text('${p['shop_address'] ?? ''}\nVers : ${p['city'] ?? '—'}'),
                  isThreeLine: true,
                  trailing: FilledButton(
                    onPressed: couriers.isEmpty ? null : () => _assign(p, couriers),
                    child: const Text('Affecter'),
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
