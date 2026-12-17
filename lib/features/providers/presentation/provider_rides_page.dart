import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../data/provider_modules.dart';
import '../data/provider_repository.dart';

/// Côté chauffeur : courses demandées autour de soi et courses acceptées.
class ProviderRidesPage extends ConsumerStatefulWidget {
  const ProviderRidesPage({super.key});

  @override
  ConsumerState<ProviderRidesPage> createState() => _ProviderRidesPageState();
}

class _ProviderRidesPageState extends ConsumerState<ProviderRidesPage> {
  late Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _future;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<(List<Map<String, dynamic>>, List<Map<String, dynamic>>)> _load() async {
    final repo = ref.read(providerRepositoryProvider);
    if (repo == null) return (const <Map<String, dynamic>>[], const <Map<String, dynamic>>[]);
    final results = await Future.wait([repo.openRides(), repo.myRides()]);
    return (results[0], results[1]);
  }

  Future<void> _refresh() async {
    setState(() => _future = _load());
    await _future;
  }

  void _show(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _run(String id, Future<void> Function() action, String done) async {
    if (_busy.contains(id)) return;
    setState(() => _busy.add(id));
    try {
      await action();
      _show(done);
      await _refresh();
    } catch (error) {
      _show(providerErrorMessage(error));
    } finally {
      if (mounted) setState(() => _busy.remove(id));
    }
  }

  static String _place(Object? value) {
    if (value is! Map) return 'Position non précisée';
    final label = '${value['label'] ?? ''}'.trim();
    if (label.isNotEmpty) return label;
    final lat = value['latitude'];
    final lng = value['longitude'];
    if (lat is num && lng is num) {
      return '${lat.toStringAsFixed(5)}, ${lng.toStringAsFixed(5)}';
    }
    return 'Position non précisée';
  }

  Future<void> _openMap(Object? value) async {
    if (value is! Map) return;
    final lat = value['latitude'];
    final lng = value['longitude'];
    if (lat is! num || lng is! num) return;
    final uri = Uri.parse(
      'https://www.google.com/maps/search/?api=1&query=$lat,$lng',
    );
    if (!await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      _show('Impossible d’ouvrir la carte.');
    }
  }

  static const _statusLabels = <String, String>{
    'ASSIGNED': 'Acceptée',
    'DRIVER_ARRIVING': 'En route vers le client',
    'IN_RIDE': 'Course en cours',
    'COMPLETED': 'Terminée',
    'CANCELLED': 'Annulée',
  };

  Widget _places(Map<String, dynamic> ride) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: () => _openMap(ride['pickup']),
          icon: const Icon(Icons.trip_origin),
          label: Text('Départ : ${_place(ride['pickup'])}'),
        ),
        TextButton.icon(
          onPressed: () => _openMap(ride['destination']),
          icon: const Icon(Icons.place_outlined),
          label: Text('Arrivée : ${_place(ride['destination'])}'),
        ),
      ],
    );
  }

  Widget _openCard(ProviderRepository repo, Map<String, dynamic> ride) {
    final id = '${ride['id']}';
    final fare = ride['fare_estimate'];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Demandée le ${providerDateText(ride['created_at'])}',
              style: Theme.of(context).textTheme.labelMedium,
            ),
            _places(ride),
            if (fare != null) Text('Estimation : ${fcfaText(fare)}'),
            const SizedBox(height: 8),
            FilledButton(
              onPressed: _busy.contains(id)
                  ? null
                  : () => _run(
                        id,
                        () => repo.acceptRide(id),
                        'Course acceptée. Le client est prévenu.',
                      ),
              child: const Text('Accepter la course'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _myCard(ProviderRepository repo, Map<String, dynamic> ride) {
    final id = '${ride['id']}';
    final status = '${ride['status'] ?? ''}';
    final busy = _busy.contains(id);
    final (String, String, String)? next = switch (status) {
      'ASSIGNED' => ('DRIVER_ARRIVING', 'Je pars chercher le client', 'Le client sait que vous arrivez.'),
      'DRIVER_ARRIVING' => ('IN_RIDE', 'Le client est à bord', 'Bonne route.'),
      'IN_RIDE' => ('COMPLETED', 'Course terminée', 'Course terminée.'),
      _ => null,
    };
    final name = '${ride['customer_name'] ?? ''}'.trim();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              _statusLabels[status] ?? status,
              style: Theme.of(context).textTheme.titleSmall,
            ),
            if (name.isNotEmpty) Text('Client : $name'),
            _places(ride),
            if (ride['fare_estimate'] != null)
              Text('Estimation : ${fcfaText(ride['fare_estimate'])}'),
            if (next != null) ...[
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: busy
                        ? null
                        : () => _run(id, () => repo.rideStep(id, next.$1), next.$3),
                    child: Text(next.$2),
                  ),
                  if (status == 'ASSIGNED')
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => _run(
                                id,
                                () => repo.rideStep(id, 'RELEASE'),
                                'Course rendue aux autres chauffeurs.',
                              ),
                      child: const Text('Je ne peux plus la faire'),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.watch(providerRepositoryProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Courses'),
        actions: const [AccountSessionActionButton()],
      ),
      body: repo == null
          ? const Center(child: Text('Connexion au serveur indisponible.'))
          : RefreshIndicator(
              onRefresh: _refresh,
              child: FutureBuilder(
                future: _future,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return ListView(
                      padding: const EdgeInsets.all(24),
                      children: [Text(providerErrorMessage(snapshot.error!))],
                    );
                  }
                  final (open, mine) = snapshot.data!;
                  final active = mine
                      .where((r) => const {'ASSIGNED', 'DRIVER_ARRIVING', 'IN_RIDE'}
                          .contains(r['status']))
                      .toList();
                  final past = mine.where((r) => !active.contains(r)).toList();
                  final textTheme = Theme.of(context).textTheme;
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      if (active.isNotEmpty) ...[
                        Text('Mes courses en cours', style: textTheme.titleMedium),
                        ...active.map((r) => _myCard(repo, r)),
                        const SizedBox(height: 16),
                      ],
                      Text('Courses demandées', style: textTheme.titleMedium),
                      if (open.isEmpty)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 12),
                          child: Text(
                            'Aucune course en attente pour le moment. Tirez vers le bas pour actualiser.',
                          ),
                        ),
                      ...open.map((r) => _openCard(repo, r)),
                      if (past.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text('Historique (30 jours)', style: textTheme.titleMedium),
                        ...past.map((r) => _myCard(repo, r)),
                      ],
                    ],
                  );
                },
              ),
            ),
    );
  }
}
