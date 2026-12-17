import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/widgets/account_session_action_button.dart';
import '../data/provider_modules.dart';
import '../data/provider_repository.dart';
import 'provider_listing_form_page.dart';

/// Annonces du prestataire dans une rubrique : ajout, modification, pause.
class ProviderListingsPage extends ConsumerStatefulWidget {
  const ProviderListingsPage({super.key, required this.moduleCode});

  final String moduleCode;

  @override
  ConsumerState<ProviderListingsPage> createState() => _ProviderListingsPageState();
}

class _ProviderListingsPageState extends ConsumerState<ProviderListingsPage> {
  late Future<List<Map<String, dynamic>>> _future;
  final Set<String> _busy = {};

  ProviderModule? get _module => providerModules[widget.moduleCode];

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(providerRepositoryProvider);
    if (repo == null || _module == null) return const [];
    return repo.listings(widget.moduleCode);
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  void _show(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _edit([Map<String, dynamic>? row]) async {
    final module = _module;
    if (module == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProviderListingFormPage(module: module, initial: row),
      ),
    );
    if (saved == true) {
      _show(module.reviewed
          ? 'Enregistré. L’équipe vérifie l’annonce avant de la mettre en ligne.'
          : 'Enregistré et visible par les clients.');
      await _refresh();
    }
  }

  Future<void> _toggle(Map<String, dynamic> row, bool active) async {
    final id = row['id']?.toString();
    final repo = ref.read(providerRepositoryProvider);
    if (id == null || repo == null || _busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      await repo.setActive(widget.moduleCode, id, active);
      await _refresh();
    } catch (error) {
      _show(providerErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  Future<void> _cancelTrip(Map<String, dynamic> row) async {
    final id = row['id']?.toString();
    final repo = ref.read(providerRepositoryProvider);
    if (id == null || repo == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Annuler ce départ ?'),
        content: const Text('Il ne sera plus proposé aux clients.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Garder'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Annuler le départ'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await repo.cancelTrip(id);
      _show('Départ annulé.');
      await _refresh();
    } catch (error) {
      _show(providerErrorMessage(error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final module = _module;
    if (module == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Rubrique')),
        body: const Center(child: Text('Rubrique inconnue.')),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(module.label),
        actions: const [AccountSessionActionButton()],
      ),
      floatingActionButton: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          final count = snapshot.data?.length ?? 0;
          if (module.single && count > 0) return const SizedBox.shrink();
          return FloatingActionButton.extended(
            onPressed: () => _edit(),
            icon: const Icon(Icons.add),
            label: Text('Ajouter ${module.itemLabel}'),
          );
        },
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(providerErrorMessage(snapshot.error!), textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: _refresh, child: const Text('Réessayer')),
                  ],
                ),
              ),
            );
          }
          final rows = snapshot.data ?? const [];
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
              children: [
                if (module.help != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(module.help!, style: Theme.of(context).textTheme.bodySmall),
                  ),
                if (rows.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 48),
                    child: Column(
                      children: [
                        Icon(module.icon, size: 48),
                        const SizedBox(height: 12),
                        Text(
                          'Rien de publié pour l’instant.\nAjoutez ${module.itemLabel} pour être visible.',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                for (final row in rows) _tile(context, module, row),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _tile(BuildContext context, ProviderModule module, Map<String, dynamic> row) {
    final id = row['id']?.toString() ?? '';
    final active = row['active'] != false;
    final review = row['verification_status']?.toString();
    final subtitle = module.subtitle(row);
    final isTrip = module.code == 'TRANSPORT_TRIP';
    final tripOpen = isTrip && const ['SCHEDULED', 'BOARDING'].contains(row['status']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 8, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ListTile(
              title: Text(module.title(row)),
              subtitle: subtitle.isEmpty ? null : Text(subtitle),
              onTap: (!isTrip || row['status'] == 'SCHEDULED') ? () => _edit(row) : null,
              trailing: module.canPause
                  ? Switch(
                      value: active,
                      onChanged: _busy.contains(id) ? null : (v) => _toggle(row, v),
                    )
                  : null,
            ),
            Padding(
              padding: const EdgeInsets.only(left: 16, bottom: 6),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (module.canPause)
                    Text(active ? 'En ligne' : 'En pause',
                        style: Theme.of(context).textTheme.bodySmall),
                  if (review == 'PENDING')
                    const _Tag('En vérification', Colors.orange),
                  if (review == 'REJECTED')
                    const _Tag('Refusée : corrigez puis enregistrez', Colors.red),
                  if (review == 'VERIFIED') const _Tag('Vérifiée', Colors.green),
                  if (tripOpen)
                    TextButton(
                      onPressed: () => _cancelTrip(row),
                      child: const Text('Annuler ce départ'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag(this.label, this.color);

  final String label;
  final MaterialColor color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.shade50,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.shade200),
      ),
      child: Text(label, style: TextStyle(color: color.shade800, fontSize: 12)),
    );
  }
}
