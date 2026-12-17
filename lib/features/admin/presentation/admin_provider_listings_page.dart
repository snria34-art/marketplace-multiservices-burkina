import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/security/personal_code.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../../providers/data/provider_modules.dart';
import '../../providers/data/provider_repository.dart';

/// Annonces sensibles (immobilier, hébergement, location de véhicules)
/// en attente de vérification avant d'être visibles par les clients.
class AdminProviderListingsPage extends ConsumerStatefulWidget {
  const AdminProviderListingsPage({super.key});

  @override
  ConsumerState<AdminProviderListingsPage> createState() =>
      _AdminProviderListingsPageState();
}

class _AdminProviderListingsPageState
    extends ConsumerState<AdminProviderListingsPage> {
  late Future<List<Map<String, dynamic>>> _future;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(providerRepositoryProvider);
    if (repo == null) return const [];
    return repo.pendingListings();
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  Future<String?> _note() async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Motif du refus'),
        content: TextField(
          controller: controller,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          maxLength: 1000,
          decoration: const InputDecoration(
            hintText: 'Ce qu’il faut corriger (5 caractères minimum).',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Refuser'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (result == null || result.length < 5) return null;
    return result;
  }

  Future<void> _review(Map<String, dynamic> item, String decision) async {
    final repo = ref.read(providerRepositoryProvider);
    final id = '${item['id']}';
    if (repo == null || _busy.contains(id)) return;
    String? note;
    if (decision == 'REJECT') {
      note = await _note();
      if (note == null || !mounted) return;
    }
    final confirmed = await confirmWithPersonalCode(
      context,
      ref,
      reason: decision == 'APPROVE'
          ? 'Confirmez la mise en ligne de cette annonce.'
          : 'Confirmez le refus de cette annonce.',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy.add(id));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await repo.reviewListing('${item['module']}', id, decision, note: note);
      messenger.showSnackBar(SnackBar(
        content: Text(decision == 'APPROVE'
            ? 'Annonce en ligne. Le prestataire est prévenu.'
            : 'Annonce refusée. Le prestataire est prévenu.'),
      ));
      await _refresh();
    } catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(providerErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Annonces à vérifier'),
        actions: [
          IconButton(onPressed: _refresh, icon: const Icon(Icons.refresh)),
          const AccountSessionActionButton(),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(providerErrorMessage(snapshot.error!)),
              ),
            );
          }
          final items = snapshot.data ?? const [];
          if (items.isEmpty) {
            return const Center(child: Text('Aucune annonce en attente.'));
          }
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView.separated(
              padding: const EdgeInsets.all(12),
              itemCount: items.length,
              separatorBuilder: (_, _) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final item = items[index];
                final id = '${item['id']}';
                final busy = _busy.contains(id);
                final module = providerModules['${item['module']}'];
                final description = '${item['description'] ?? ''}'.trim();
                return Card(
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          module?.label ?? '${item['module']}',
                          style: Theme.of(context).textTheme.labelMedium,
                        ),
                        Text(
                          '${item['title'] ?? 'Sans titre'}',
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        if ('${item['details'] ?? ''}'.isNotEmpty)
                          Text('${item['details']}'),
                        Text('Prestataire : ${item['provider_name'] ?? '-'}'),
                        if (description.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(description),
                        ],
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            FilledButton.icon(
                              onPressed: busy ? null : () => _review(item, 'APPROVE'),
                              icon: const Icon(Icons.check_circle_outline),
                              label: const Text('Mettre en ligne'),
                            ),
                            OutlinedButton.icon(
                              onPressed: busy ? null : () => _review(item, 'REJECT'),
                              icon: const Icon(Icons.cancel_outlined),
                              label: const Text('Refuser'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          );
        },
      ),
    );
  }
}
