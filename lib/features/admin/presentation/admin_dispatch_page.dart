import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/providers/repository_providers.dart';
import 'admin_missions_labels.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/status_text.dart';

typedef _DispatchData = (
  List<Map<String, dynamic>>,
  List<Map<String, dynamic>>,
  List<Map<String, dynamic>>,
);

/// Affectation des colis prêts aux livreurs et suivi des missions en cours.
class AdminDispatchPage extends ConsumerStatefulWidget {
  const AdminDispatchPage({super.key});

  @override
  ConsumerState<AdminDispatchPage> createState() => _AdminDispatchPageState();
}

class _AdminDispatchPageState extends ConsumerState<AdminDispatchPage> {
  late Future<_DispatchData> _future = _load();

  Future<_DispatchData> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) {
      return (const <Map<String, dynamic>>[], const <Map<String, dynamic>>[], const <Map<String, dynamic>>[]);
    }
    List<Map<String, dynamic>> maps(dynamic raw) => raw is List
        ? raw.map((r) => Map<String, dynamic>.from(r as Map)).toList()
        : const [];
    final results = await Future.wait([
      client.rpc('admin_unassigned_packages'),
      client.rpc('admin_list_couriers'),
      client.rpc('admin_active_missions'),
    ]);
    return (maps(results[0]), maps(results[1]), maps(results[2]));
  }

  Future<void> _takeBack(Map<String, dynamic> mission) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Reprendre cette mission ?'),
        content: Text('${mission['courier_name'] ?? 'Le livreur'} est prévenu, et le colis revient dans la liste '
            'pour être confié à un autre livreur.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Reprendre')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await ref.read(supabaseProvider)!.rpc('admin_take_back_mission', params: {
        'p_assignment_id': mission['assignment_id'],
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mission reprise : confiez le colis à un autre livreur.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(adminMissionError(error))));
    }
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
              subtitle: Text('${c['phone'] ?? ''} • ${countText(c['active_missions'], 'mission(s)')} en cours'),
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
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(adminDispatchError(error) ??
              'Affectation impossible. ${friendlyError(error)}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Livraisons et livreurs'),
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
      body: FutureBuilder<_DispatchData>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(child: Text('Chargement impossible. ${friendlyError(snapshot.error)}'));
          }
          final (packages, couriers, missions) = snapshot.data!;
          final late = missions.where((m) => adminMissionLateLabel(m['late_reason']?.toString()) != null).length;
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              Text('Colis en attente de livreur (${packages.length})',
                  style: const TextStyle(fontWeight: FontWeight.w800)),
              const SizedBox(height: 8),
              if (packages.isEmpty)
                const Card(child: ListTile(title: Text('Aucun colis en attente de livreur.'))),
              for (final p in packages)
                Card(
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
                ),
              const SizedBox(height: 16),
              Text(
                late == 0
                    ? 'Missions en cours (${missions.length})'
                    : 'Missions en cours (${missions.length}), dont $late en retard',
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 8),
              if (missions.isEmpty)
                const Card(child: ListTile(title: Text('Aucune mission en cours.'))),
              for (final m in missions) _MissionCard(mission: m, onTakeBack: () => _takeBack(m)),
            ],
          );
        },
      ),
    );
  }
}

class _MissionCard extends StatelessWidget {
  const _MissionCard({required this.mission, required this.onTakeBack});

  final Map<String, dynamic> mission;
  final VoidCallback onTakeBack;

  @override
  Widget build(BuildContext context) {
    final late = adminMissionLateLabel(mission['late_reason']?.toString());
    final scheme = Theme.of(context).colorScheme;
    final lines = <String>[
      '${mission['courier_name'] ?? 'Livreur'}${mission['courier_phone'] == null ? '' : ' • ${mission['courier_phone']}'}',
      adminMissionStatusLabel(mission['status']?.toString()),
      ?late,
    ];
    return Card(
      child: ListTile(
        leading: Icon(late == null ? Icons.delivery_dining : Icons.schedule,
            color: late == null ? null : scheme.error),
        title: Text('Commande ${mission['order_ref'] ?? ''} • ${mission['shop_name'] ?? ''}'),
        subtitle: Text(lines.join('\n'),
            style: late == null ? null : TextStyle(color: scheme.error)),
        isThreeLine: true,
        trailing: mission['can_take_back'] == true
            ? OutlinedButton(onPressed: onTakeBack, child: const Text('Reprendre'))
            : null,
      ),
    );
  }
}
