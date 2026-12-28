import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/status_text.dart';
import '../../../core/format/date_text.dart';

class AdminPlatformHealthPage extends ConsumerStatefulWidget {
  const AdminPlatformHealthPage({super.key});

  @override
  ConsumerState<AdminPlatformHealthPage> createState() =>
      _AdminPlatformHealthPageState();
}

class _AdminPlatformHealthPageState
    extends ConsumerState<AdminPlatformHealthPage> {
  late Future<Map<String, dynamic>> _future;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<Map<String, dynamic>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null || client.auth.currentUser == null) {
      throw StateError('Authentification administrateur requise.');
    }
    final health = await client.rpc('get_platform_health');
    final repairs = await client.rpc(
      'get_platform_repair_audit',
      params: {'p_limit': 20},
    );
    return {
      'checks': health is List ? health : const [],
      'repairs': repairs is List ? repairs : const [],
    };
  }

  Future<void> _runMonitor() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _running = true);
    try {
      await client.functions.invoke('platform-health-monitor');
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Vérification des services terminée.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Vérification impossible. ${friendlyError(error)}')),
      );
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _rollbackRepair(Map<String, dynamic> row) async {
    final details = row['details'] is Map
        ? Map<String, dynamic>.from(row['details'] as Map)
        : const <String, dynamic>{};
    final backupId = details['backup_id']?.toString();
    if (backupId == null || backupId.isEmpty) return;
    try {
      final client = ref.read(supabaseProvider);
      if (client == null) throw StateError('Service indisponible.');
      await client.rpc('rollback_platform_repair', params: {'p_backup_id': backupId});
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Réparation annulée à partir de sa sauvegarde.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Annulation impossible. ${friendlyError(error)}')),
      );
    }
  }

  Future<void> _runRepairs() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    try {
      final count = await client.rpc('admin_run_safe_platform_repairs');
      if (!mounted) return;
      setState(() => _future = _load());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Réparations réversibles appliquées : $count')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Réparation refusée. ${friendlyError(error)}')),
      );
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'UP':
        return 'Disponible';
      case 'DEGRADED':
        return 'Dégradé';
      case 'DOWN':
        return 'Indisponible';
      case 'NOT_CONFIGURED':
        return 'Clé non configurée';
      default:
        return 'Non testé';
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case 'UP':
        return AppColors.green;
      case 'DOWN':
        return AppColors.danger;
      case 'DEGRADED':
        return AppColors.warning;
      default:
        return Colors.grey;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Surveillance et réparations'),
        actions: [
          IconButton(
            onPressed: () => setState(() => _future = _load()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Accès impossible. ${friendlyError(snapshot.error)}\n\n'
                  'Un compte administrateur actif est nécessaire.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          final data = snapshot.data ?? const {};
          final checks = data['checks'] as List? ?? const [];
          final repairs = data['repairs'] as List? ?? const [];
          return ListView(
            padding: const EdgeInsets.all(12),
            children: [
              FilledButton.icon(
                onPressed: _running ? null : _runMonitor,
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.monitor_heart_outlined),
                label: const Text('Vérifier les services maintenant'),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _runRepairs,
                icon: const Icon(Icons.build_circle_outlined),
                label: const Text('Exécuter les réparations sûres'),
              ),
              const SizedBox(height: 16),
              Text('État des services', style: Theme.of(context).textTheme.titleLarge),
              if (checks.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Aucun contrôle externe enregistré pour le moment.'),
                ),
              ...checks.map((raw) {
                final row = Map<String, dynamic>.from(raw as Map);
                final status = row['status']?.toString() ?? 'NOT_TESTED';
                final details = row['details'] is Map
                    ? Map<String, dynamic>.from(row['details'] as Map)
                    : const <String, dynamic>{};
                return Card(
                  child: ListTile(
                    leading: Icon(Icons.circle, color: _statusColor(status), size: 14),
                    title: Text(row['component']?.toString() ?? 'Service'),
                    subtitle: Text(
                      '${_statusLabel(status)} • ${row['response_ms'] ?? '-'} ms\n'
                      '${details['reason'] ?? details['http_status'] ?? ''}',
                    ),
                    trailing: Text(
                      row['checked_at']?.toString() ?? '',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                );
              }),
              const SizedBox(height: 16),
              Text('Journal des réparations', style: Theme.of(context).textTheme.titleLarge),
              if (repairs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text('Aucune réparation enregistrée.'),
                ),
              ...repairs.map((raw) {
                final row = Map<String, dynamic>.from(raw as Map);
                return ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(repairLabel(row['repair_code'])),
                  subtitle: Text(repairStatusLabel(row['status'])),
                  trailing: row['status'] == 'APPLIED'
                      ? IconButton(
                          tooltip: 'Annuler avec la sauvegarde',
                          onPressed: () => _rollbackRepair(row),
                          icon: const Icon(Icons.undo),
                        )
                      : Text(frDateTime(row['created_at']), style: const TextStyle(fontSize: 12)),
                );
              }),
              const SizedBox(height: 12),
              const Text(
                'Les réparations automatiques ne touchent pas aux commandes, paiements, soldes ou comptes. Chaque opération autorisée est sauvegardée et journalisée.',
              ),
            ],
          );
        },
      ),
    );
  }
}
