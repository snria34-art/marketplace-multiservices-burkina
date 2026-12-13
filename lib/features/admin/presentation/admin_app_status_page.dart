import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/providers/repository_providers.dart';
import '../../../core/status/app_status.dart';

/// Message clair pour les erreurs de la base sur cette page.
String appStatusErrorLabel(Object error) {
  final text = error.toString();
  if (text.contains('owner_only')) return 'Réservé au propriétaire.';
  if (text.contains('admin_only')) return 'Réservé aux administrateurs.';
  return 'Action impossible. Réessayez.';
}

/// État de l'App : interrupteurs de secours (propriétaire) et erreurs récentes.
class AdminAppStatusPage extends ConsumerStatefulWidget {
  const AdminAppStatusPage({super.key});

  @override
  ConsumerState<AdminAppStatusPage> createState() => _AdminAppStatusPageState();
}

class _AdminAppStatusPageState extends ConsumerState<AdminAppStatusPage> {
  bool _loading = true;
  bool _maintenance = false;
  bool _paused = false;
  String _feeMode = 'FREE';
  List<Map<String, dynamic>> _errors = const [];
  final _message = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _message.dispose();
    super.dispose();
  }

  void _say(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return;
    setState(() => _loading = true);
    try {
      final status = AppStatus.fromJson(await client.rpc('get_app_status'));
      _maintenance = status.maintenance;
      _paused = status.checkoutPaused;
      _message.text = status.message;
      final fee = await client
          .from('platform_settings')
          .select('value')
          .eq('key', 'delivery_fee_mode')
          .maybeSingle();
      _feeMode = (fee?['value'] is Map ? fee!['value']['mode'] : null)?.toString() ?? 'FREE';
      final errs = await client.rpc('admin_recent_client_errors', params: {'p_hours': 24});
      _errors = errs is List
          ? errs.map((e) => Map<String, dynamic>.from(e as Map)).toList()
          : const [];
    } catch (e) {
      _say(appStatusErrorLabel(e));
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveStatus() async {
    try {
      await ref.read(supabaseProvider)!.rpc('owner_set_app_status', params: {
        'p_maintenance': _maintenance,
        'p_checkout_paused': _paused,
        'p_message': _message.text.trim(),
      });
      ref.invalidate(appStatusProvider);
      _say('État enregistré. Les utilisateurs le voient d’ici 1 minute.');
    } catch (e) {
      _say(appStatusErrorLabel(e));
    }
    _load();
  }

  Future<void> _setFee(String mode) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(mode == 'FREE'
            ? 'Livraison gratuite à la commande ?'
            : 'Appliquer les tarifs de livraison ?'),
        content: Text(mode == 'FREE'
            ? 'Le client ne paie aucun frais de livraison à la commande. Le prix est fixé par le livreur.'
            : 'Le client paie les frais calculés avec les règles de prix de livraison.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Non')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Confirmer')),
        ],
      ),
    );
    if (yes != true) return;
    try {
      await ref
          .read(supabaseProvider)!
          .rpc('owner_set_delivery_fee_mode', params: {'p_mode': mode});
      _say('Frais de livraison mis à jour.');
    } catch (e) {
      _say(appStatusErrorLabel(e));
    }
    _load();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('État de l’App'),
        actions: [
          IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Interrupteurs de secours (propriétaire)',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                        SwitchListTile(
                          value: _maintenance,
                          onChanged: (v) => setState(() => _maintenance = v),
                          title: const Text('Maintenance'),
                          subtitle: const Text(
                              'Bannière pour tous et nouvelles commandes suspendues.'),
                        ),
                        SwitchListTile(
                          value: _paused,
                          onChanged: (v) => setState(() => _paused = v),
                          title: const Text('Suspendre les nouvelles commandes'),
                          subtitle: const Text(
                              'Le catalogue reste visible. Les commandes en cours continuent.'),
                        ),
                        TextField(
                          controller: _message,
                          maxLength: 300,
                          decoration: const InputDecoration(
                              labelText: 'Message affiché (facultatif)'),
                        ),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FilledButton(
                              onPressed: _saveStatus, child: const Text('Enregistrer')),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Frais de livraison à la commande',
                            style: TextStyle(fontWeight: FontWeight.w800)),
                        const SizedBox(height: 4),
                        Text(_feeMode == 'FREE'
                            ? 'Actuellement : gratuit (le livreur fixe son prix).'
                            : 'Actuellement : tarifs calculés par les règles de prix.'),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            OutlinedButton(
                              onPressed: _feeMode == 'FREE' ? null : () => _setFee('FREE'),
                              child: const Text('Gratuit'),
                            ),
                            OutlinedButton(
                              onPressed: _feeMode == 'RULES' ? null : () => _setFee('RULES'),
                              child: const Text('Appliquer les tarifs'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text('Erreurs de l’App (24 dernières heures)',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                if (_errors.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(12),
                    child: Text('Aucune erreur signalée. 👍'),
                  ),
                for (final e in _errors)
                  Card(
                    child: ListTile(
                      leading: CircleAvatar(child: Text('${e['occurrences']}')),
                      title: Text('${e['message']}',
                          maxLines: 3, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${e['users']} utilisateur(s) · ${e['platform'] ?? ''} '
                        '${e['app_version'] ?? ''}\n${e['route'] ?? ''} · ${e['last_seen']}',
                      ),
                      isThreeLine: true,
                    ),
                  ),
              ],
            ),
    );
  }
}
