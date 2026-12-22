import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';

/// Titre lisible d'une anomalie : « 3 · Commandes payées sans paiement réussi ».
String agentFindingLine(Map<String, dynamic> finding) =>
    '${finding['count']} · ${finding['title']}';

String agentStatusLabel(String? status) => switch (status) {
      'OK' => 'Rien à signaler',
      'ALERT' => 'À vérifier',
      _ => 'Jamais lancé',
    };

/// Agents de surveillance : lecture seule, aucune modification d'argent.
/// L'agent financier n'est visible et lançable que par le propriétaire.
class AdminAgentsPage extends ConsumerStatefulWidget {
  const AdminAgentsPage({super.key});

  @override
  ConsumerState<AdminAgentsPage> createState() => _AdminAgentsPageState();
}

class _AdminAgentsPageState extends ConsumerState<AdminAgentsPage> {
  late Future<List<Map<String, dynamic>>> _future = _load();
  String? _running;
  final Map<String, Map<String, dynamic>> _results = {};

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('admin_agents_overview');
    return [
      if (rows is List)
        for (final r in rows)
          if (r is Map) Map<String, dynamic>.from(r),
    ];
  }

  Future<void> _run(String code) async {
    setState(() => _running = code);
    try {
      final res = await ref
          .read(supabaseProvider)!
          .rpc('admin_run_agent', params: {'p_code': code});
      if (res is Map) _results[code] = Map<String, dynamic>.from(res);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Lancement impossible.')),
        );
      }
    }
    if (mounted) {
      setState(() {
        _running = null;
        _future = _load();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Agents de surveillance')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: TextButton(
                onPressed: () => setState(() => _future = _load()),
                child: const Text('Chargement impossible. Réessayer'),
              ),
            );
          }
          final rows = snap.data ?? const [];
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              const Padding(
                padding: EdgeInsets.only(bottom: 8),
                child: Text(
                  'Ces agents lisent les données et signalent les anomalies. '
                  'Ils ne modifient jamais l’argent. La finance est réservée au propriétaire.',
                ),
              ),
              for (final a in rows) _card(a),
            ],
          );
        },
      ),
    );
  }

  Widget _card(Map<String, dynamic> a) {
    final code = a['code'].toString();
    final locked = a['locked'] == true;
    final result = _results[code];
    final status = (result?['status'] ?? a['last_status'])?.toString();
    final findings = (result?['findings'] as List?)
            ?.whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList() ??
        const <Map<String, dynamic>>[];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  locked
                      ? Icons.lock_outline
                      : status == 'ALERT'
                          ? Icons.warning_amber_rounded
                          : Icons.verified_outlined,
                  color: status == 'ALERT' ? AppColors.red : null,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('${a['name']}',
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
              ],
            ),
            Text('${a['description']}'),
            const SizedBox(height: 4),
            Text(locked
                ? 'Réservé au propriétaire.'
                : (result?['summary'] ?? a['last_summary'] ?? agentStatusLabel(status))
                    .toString()),
            for (final f in findings)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text('• ${agentFindingLine(f)}'),
              ),
            if (!locked)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _running != null ? null : () => _run(code),
                  icon: _running == code
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: Text(code == 'ORCHESTRATEUR'
                      ? 'Rapport du jour'
                      : 'Lancer le contrôle'),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
