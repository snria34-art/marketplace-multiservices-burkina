import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/location/device_location_service.dart';
import '../data/transport_agent_repository.dart';
import '../transport_agent_labels.dart';
import 'bus_ticket_scan_page.dart';
import '../../../core/format/error_text.dart';
import '../../common/presentation/handover_code.dart';
import '../../../core/format/status_text.dart';

/// Espace des agents de transport : un onglet par compte validé
/// (taxi, bus, fret, colis, location, mécanicien).
class TransportAgentPage extends ConsumerStatefulWidget {
  const TransportAgentPage({super.key});

  @override
  ConsumerState<TransportAgentPage> createState() => _TransportAgentPageState();
}

class _TransportAgentPageState extends ConsumerState<TransportAgentPage> {
  late Future<(List<Map<String, dynamic>>, Map<String, dynamic>)> _future = _load();
  Timer? _locationTimer;
  bool _sharing = false;

  Future<(List<Map<String, dynamic>>, Map<String, dynamic>)> _load() async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return (const <Map<String, dynamic>>[], const <String, dynamic>{});
    final agents = await repo.myAgents();
    // L'agent d'achat au marché a son propre espace (/agent-marche).
    final approved = agents.where((a) => a['status'] == 'APPROVED' && a['kind'] != 'MARKET').toList();
    final earnings = approved.isEmpty ? const <String, dynamic>{} : await repo.earnings();
    return (approved, earnings);
  }

  void _reload() => setState(() => _future = _load());

  @override
  void dispose() {
    _locationTimer?.cancel();
    super.dispose();
  }

  Future<void> _sendPosition() async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    final p = await DeviceLocationService.current();
    await repo.shareLocation(p.latitude, p.longitude, p.accuracy);
  }

  Future<void> _toggleSharing(bool on) async {
    _locationTimer?.cancel();
    if (!on) {
      setState(() => _sharing = false);
      return;
    }
    try {
      await _sendPosition();
      if (!mounted) return;
      setState(() => _sharing = true);
      _locationTimer = Timer.periodic(const Duration(seconds: 30), (_) {
        unawaited(_sendPosition().catchError((_) {}));
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(transportErrorMessage(error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(List<Map<String, dynamic>>, Map<String, dynamic>)>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return Scaffold(
            appBar: AppBar(title: const Text('Espace transport')),
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        if (snapshot.hasError) {
          return Scaffold(
            appBar: AppBar(title: const Text('Espace transport')),
            body: Center(child: Text('Chargement impossible. ${friendlyError(snapshot.error)}')),
          );
        }
        final (agents, earnings) = snapshot.data!;
        if (agents.isEmpty) {
          return Scaffold(
            appBar: AppBar(title: const Text('Espace transport')),
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text('Aucun compte d’agent validé pour le moment.', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => context.push('/partenaire'),
                      child: const Text('Devenir agent de transport'),
                    ),
                  ],
                ),
              ),
            ),
          );
        }
        return DefaultTabController(
          length: agents.length,
          child: Scaffold(
            appBar: AppBar(
              title: const Text('Espace transport'),
              actions: [IconButton(onPressed: _reload, icon: const Icon(Icons.refresh), tooltip: 'Actualiser')],
              bottom: agents.length > 1
                  ? TabBar(
                      isScrollable: true,
                      tabs: [for (final a in agents) Tab(text: transportKindLabel('${a['kind']}'))],
                    )
                  : null,
            ),
            body: Column(
              children: [
                _EarningsCard(earnings: earnings),
                if (agents.any((a) => const {'TAXI', 'FREIGHT', 'PARCEL', 'MECHANIC'}.contains(a['kind'])))
                  SwitchListTile(
                    dense: true,
                    secondary: const Icon(Icons.my_location),
                    title: const Text('Partager ma position avec mes clients'),
                    subtitle: const Text('Toutes les 30 secondes, tant que cette page est ouverte.'),
                    value: _sharing,
                    onChanged: _toggleSharing,
                  ),
                Expanded(
                  child: TabBarView(
                    physics: agents.length > 1 ? null : const NeverScrollableScrollPhysics(),
                    children: [
                      for (final a in agents)
                        a['kind'] == 'BUS' ? const _BusTab() : _AgentKindTab(agent: a, onChanged: _reload),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EarningsCard extends StatelessWidget {
  const _EarningsCard({required this.earnings});

  final Map<String, dynamic> earnings;

  @override
  Widget build(BuildContext context) {
    final rating = earnings['rating'] is Map ? earnings['rating'] as Map : const {};
    final count = int.tryParse('${rating['count']}') ?? 0;
    return Card(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Mes gains', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('Aujourd’hui : ${fcfaText(earnings['today'])} • Ce mois : ${fcfaText(earnings['month'])}'),
            Text('${countText(earnings['jobs'] ?? 0, 'service(s) terminé(s)')} • '
                '${count == 0 ? 'pas encore de note' : 'note ${rating['average']}/5 ($count avis)'}'),
            const Text('Le client vous paie directement, en espèces ou par Mobile Money.',
                style: TextStyle(fontSize: 12)),
          ],
        ),
      ),
    );
  }
}

/// Taxi, fret, colis, location ou mécanicien : demandes ouvertes et mes courses.
class _AgentKindTab extends ConsumerStatefulWidget {
  const _AgentKindTab({required this.agent, required this.onChanged});

  final Map<String, dynamic> agent;
  final VoidCallback onChanged;

  @override
  ConsumerState<_AgentKindTab> createState() => _AgentKindTabState();
}

class _AgentKindTabState extends ConsumerState<_AgentKindTab> {
  String get _kind => '${widget.agent['kind']}';
  late Future<(List<Map<String, dynamic>>, Object?)> _future = _load();
  late bool _available = widget.agent['available'] == true;
  Timer? _refresh;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && !_busy) setState(() => _future = _load());
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  Future<(List<Map<String, dynamic>>, Object?)> _load() async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return (const <Map<String, dynamic>>[], null);
    final open = await repo.openRequests(_kind);
    final jobs = await repo.myJobs(_kind);
    return (open, jobs);
  }

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      setState(() => _future = _load());
      if (success.contains('terminé') || success.contains('livré') || success.contains('rendu')) {
        widget.onChanged();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(transportErrorMessage(error))));
      setState(() => _future = _load());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<num?> _askAmount(String title, {bool withNote = false, List<String>? note}) async {
    final amount = TextEditingController();
    final text = TextEditingController();
    final result = await showDialog<num>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amount,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Prix en FCFA'),
            ),
            if (withNote)
              TextField(
                controller: text,
                maxLength: 300,
                decoration: const InputDecoration(labelText: 'Diagnostic (facultatif)'),
              ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Annuler')),
          FilledButton(
            onPressed: () => Navigator.pop(d, num.tryParse(amount.text.replaceAll(' ', ''))),
            child: const Text('Envoyer'),
          ),
        ],
      ),
    );
    note?.add(text.text.trim());
    amount.dispose();
    text.dispose();
    return result;
  }

  Future<void> _actOnOpen(Map<String, dynamic> item) async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    final id = '${item['id']}';
    switch (_kind) {
      case 'TAXI':
        await _run(() => repo.acceptRide(id), 'Course acceptée. Appelez le client.');
      case 'PARCEL':
        await _run(() => repo.takeParcel(id), 'Colis pris en charge.');
      case 'FREIGHT':
        final amount = await _askAmount('Votre devis de fret');
        if (amount == null || !mounted) return;
        await _run(() => repo.quoteFreight(id, amount), 'Devis envoyé au client.');
      case 'MECHANIC':
        final note = <String>[];
        final amount = await _askAmount('Votre devis de réparation', withNote: true, note: note);
        if (amount == null || !mounted) return;
        final diagnosis = note.isEmpty || note.first.isEmpty ? null : note.first;
        await _run(() => repo.quoteMechanic(id, amount, diagnosis), 'Devis envoyé au client.');
      case 'RENTAL':
        await _run(() => repo.updateJob('RENTAL', id, 'CONFIRMED'), 'Location confirmée.');
    }
  }

  String get _openAction {
    switch (_kind) {
      case 'TAXI':
        return 'Accepter';
      case 'PARCEL':
        return 'Prendre';
      case 'RENTAL':
        return 'Confirmer';
      default:
        return 'Faire un devis';
    }
  }

  Future<void> _addRentalVehicle() async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    final values = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _TextFormDialog(
        title: 'Ajouter un véhicule à louer',
        fields: ['Type (voiture, moto…)', 'Marque', 'Modèle', 'Plaque', 'Prix par jour (FCFA)', 'Caution (FCFA)'],
        numeric: {4, 5},
        required: {0, 4},
      ),
    );
    if (values == null || !mounted) return;
    await _run(
      () => repo.addRentalVehicle(
        vehicleType: values[0],
        brand: values[1],
        model: values[2],
        registration: values[3],
        dailyPrice: num.tryParse(values[4]) ?? 0,
        deposit: num.tryParse(values[5]) ?? 0,
      ),
      'Véhicule publié.',
    );
  }

  /// Colis livré : le destinataire donne le code à 4 chiffres reçu de l'expéditeur.
  Future<void> _deliverParcel(Map<String, dynamic> job) async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    final code = await askHandoverCode(context, from: 'du destinataire');
    if (code == null || !mounted) return;
    if (!isHandoverCode(code)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text(handoverCodeFormatError)));
      return;
    }
    await _run(() => repo.deliverParcel('${job['id']}', code), 'Service terminé.');
  }

  Widget _jobCard(Map<String, dynamic> job) {
    final repo = ref.read(transportAgentRepositoryProvider);
    final status = '${job['status']}';
    final steps = transportAgentNextSteps(_kind, status);
    final phone = job['customer_phone']?.toString();
    final recipientPhone = job['recipient_phone']?.toString();
    final map = transportMapLink(job['pickup']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${job['from']} → ${job['to']}', style: const TextStyle(fontWeight: FontWeight.w700)),
            Text([
              transportStatusLabel(status),
              if (job['price'] != null) fcfaText(job['price']),
              if (job['tracking_code'] != null) 'Suivi ${job['tracking_code']}',
            ].join(' • ')),
            if (job['customer_name'] != null) Text('Client : ${job['customer_name']}'),
            if (job['recipient_name'] != null) Text('Destinataire : ${job['recipient_name']}'),
            if (job['description'] != null) Text('${job['description']}', style: const TextStyle(fontSize: 12)),
            if (_kind == 'PARCEL' && (status == 'PICKED_UP' || status == 'IN_TRANSIT'))
              const Text(
                'À la remise, demandez au destinataire le code à 4 chiffres (donné par l’expéditeur).',
                style: TextStyle(fontSize: 12),
              ),
            Wrap(
              spacing: 8,
              children: [
                if (phone != null && phone.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: phone)),
                    icon: const Icon(Icons.phone),
                    label: const Text('Appeler le client'),
                  ),
                if (recipientPhone != null && recipientPhone.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri(scheme: 'tel', path: recipientPhone)),
                    icon: const Icon(Icons.phone_forwarded),
                    label: const Text('Appeler le destinataire'),
                  ),
                if (map != null && !const {'COMPLETED', 'CANCELLED'}.contains(status))
                  OutlinedButton.icon(
                    onPressed: () => launchUrl(Uri.parse(map), mode: LaunchMode.externalApplication),
                    icon: const Icon(Icons.map_outlined),
                    label: const Text('Voir sur la carte'),
                  ),
                for (final (next, label) in steps)
                  (next == 'RELEASE' || next == 'CANCELLED')
                      ? TextButton(
                          onPressed: _busy || repo == null
                              ? null
                              : () => _run(() => repo.updateJob(_kind, '${job['id']}', next), 'C’est fait.'),
                          child: Text(label),
                        )
                      : FilledButton(
                          onPressed: _busy || repo == null
                              ? null
                              : (_kind == 'PARCEL' && next == 'DELIVERED')
                                  ? () => _deliverParcel(job)
                                  : () => _run(
                                    () => repo.updateJob(_kind, '${job['id']}', next),
                                    const {'COMPLETED', 'DELIVERED'}.contains(next)
                                        ? 'Service terminé.'
                                        : 'Étape enregistrée.',
                                  ),
                          child: Text(label),
                        ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(transportAgentRepositoryProvider);
    return FutureBuilder<(List<Map<String, dynamic>>, Object?)>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(child: Text(transportErrorMessage(snapshot.error!)));
        }
        final (open, rawJobs) = snapshot.data ?? (const <Map<String, dynamic>>[], null);
        final jobsSource = rawJobs is Map ? rawJobs['jobs'] : rawJobs;
        final jobs = jobsSource is List
            ? jobsSource.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        final vehicles = rawJobs is Map && rawJobs['vehicles'] is List
            ? (rawJobs['vehicles'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        return RefreshIndicator(
          onRefresh: () async {
            setState(() => _future = _load());
            await _future;
          },
          child: ListView(
            padding: const EdgeInsets.all(12),
            children: [
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Je suis disponible'),
                subtitle: Text('${widget.agent['zone']} • ${widget.agent['phone']}'),
                value: _available,
                onChanged: _busy || repo == null
                    ? null
                    : (v) async {
                        setState(() => _available = v);
                        await _run(() => repo.setAvailable(_kind, v),
                            v ? 'Vous recevez les nouvelles demandes.' : 'Vous ne recevez plus de demandes.');
                      },
              ),
              if (_kind == 'RENTAL') ...[
                Row(
                  children: [
                    const Expanded(child: Text('Mes véhicules', style: TextStyle(fontWeight: FontWeight.w700))),
                    TextButton.icon(
                      onPressed: _busy ? null : _addRentalVehicle,
                      icon: const Icon(Icons.add),
                      label: const Text('Ajouter'),
                    ),
                  ],
                ),
                if (vehicles.isEmpty) const Text('Ajoutez un véhicule pour recevoir des demandes de location.'),
                for (final v in vehicles)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text([v['brand'], v['model'], v['registration']].whereType<Object>().join(' ')),
                    subtitle: Text('${fcfaText(v['daily_price'])} par jour • caution ${fcfaText(v['deposit_amount'])}'),
                    value: v['active'] == true,
                    onChanged: _busy || repo == null
                        ? null
                        : (on) => _run(() => repo.setRentalVehicleActive('${v['id']}', on),
                            on ? 'Véhicule proposé à la location.' : 'Véhicule retiré.'),
                  ),
                const Divider(),
              ],
              Text(_kind == 'RENTAL' ? 'Demandes de location' : 'Demandes près de vous',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              if (open.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Aucune demande pour le moment. Vous êtes prévenu dès qu’il y en a une.'),
                ),
              for (final item in open)
                Card(
                  child: ListTile(
                    title: Text('${item['from']} → ${item['to']}'),
                    subtitle: Text([
                      if (item['price'] != null) fcfaText(item['price']),
                      if (item['distance_km'] != null) '${item['distance_km']} km',
                      if (item['pickup_km'] != null) 'à ${item['pickup_km']} km de vous',
                      if (item['weight_kg'] != null) '${item['weight_kg']} kg',
                      if (item['customer_name'] != null) '${item['customer_name']}',
                      if (item['my_quote'] != null) 'votre devis : ${fcfaText(item['my_quote'])}',
                      if (item['description'] != null) '${item['description']}',
                    ].join(' • ')),
                    trailing: FilledButton(
                      onPressed: _busy ? null : () => _actOnOpen(item),
                      child: Text(item['my_quote'] != null ? 'Changer' : _openAction),
                    ),
                  ),
                ),
              if (_kind == 'RENTAL' && open.isNotEmpty)
                Align(
                  alignment: Alignment.centerRight,
                  child: Text('Pour refuser, confirmez puis annulez.', style: Theme.of(context).textTheme.bodySmall),
                ),
              const SizedBox(height: 12),
              const Text('Mes courses', style: TextStyle(fontWeight: FontWeight.w700)),
              if (jobs.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('Rien en cours.'),
                ),
              for (final job in jobs) _jobCard(job),
            ],
          ),
        );
      },
    );
  }
}

/// Compagnie de bus : trajets, cars, départs, réservations et billets.
class _BusTab extends ConsumerStatefulWidget {
  const _BusTab();

  @override
  ConsumerState<_BusTab> createState() => _BusTabState();
}

class _BusTabState extends ConsumerState<_BusTab> {
  late Future<Map<String, dynamic>> _future = _load();
  bool _busy = false;

  Future<Map<String, dynamic>> _load() async =>
      await ref.read(transportAgentRepositoryProvider)?.companyOverview() ?? const <String, dynamic>{};

  Future<void> _run(Future<void> Function() action, String success) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(success)));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(transportErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addRoute() async {
    final repo = ref.read(transportAgentRepositoryProvider);
    final values = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _TextFormDialog(
        title: 'Nouveau trajet',
        fields: ['Ville de départ', 'Ville d’arrivée', 'Prix du billet (FCFA)', 'Durée en minutes (facultatif)'],
        numeric: {2, 3},
        required: {0, 1, 2},
      ),
    );
    if (values == null || repo == null || !mounted) return;
    await _run(() => repo.addRoute(values[0], values[1], num.tryParse(values[2]) ?? 0, int.tryParse(values[3])),
        'Trajet ajouté.');
  }

  Future<void> _addBus() async {
    final repo = ref.read(transportAgentRepositoryProvider);
    final values = await showDialog<List<String>>(
      context: context,
      builder: (_) => const _TextFormDialog(
        title: 'Nouveau car',
        fields: ['Plaque', 'Nombre de places'],
        numeric: {1},
        required: {0, 1},
      ),
    );
    if (values == null || repo == null || !mounted) return;
    await _run(() => repo.addBus(values[0], int.tryParse(values[1]) ?? 0), 'Car ajouté.');
  }

  Future<void> _addTrip(List<Map<String, dynamic>> routes, List<Map<String, dynamic>> buses) async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    if (routes.isEmpty || buses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Ajoutez d’abord un trajet et un car.')),
      );
      return;
    }
    final result = await showDialog<(String, String, DateTime)>(
      context: context,
      builder: (_) => _TripDialog(routes: routes, buses: buses),
    );
    if (result == null || !mounted) return;
    await _run(() => repo.addTrip(result.$1, result.$2, result.$3, null), 'Départ publié.');
  }

  Future<void> _showBookings(Map<String, dynamic> trip) async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _TripBookingsSheet(repo: repo, trip: trip),
    );
    if (mounted) setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    final repo = ref.read(transportAgentRepositoryProvider);
    return FutureBuilder<Map<String, dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting && !snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) return Center(child: Text(transportErrorMessage(snapshot.error!)));
        final data = snapshot.data ?? const <String, dynamic>{};
        List<Map<String, dynamic>> list(String key) => data[key] is List
            ? (data[key] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
            : const <Map<String, dynamic>>[];
        final routes = list('routes');
        final buses = list('vehicles');
        final trips = list('trips');
        return ListView(
          padding: const EdgeInsets.all(12),
          children: [
            Text('${data['company'] is Map ? (data['company'] as Map)['name'] : 'Ma compagnie'}',
                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
            const Text('Le client réserve dans l’app et paie au guichet. Vous notez le paiement, '
                'l’app crée ses billets, puis vous les scannez à l’embarquement.',
                style: TextStyle(fontSize: 12)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.icon(
                onPressed: _busy ? null : () => _addTrip(routes, buses),
                icon: const Icon(Icons.departure_board),
                label: const Text('Publier un départ'),
              ),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(builder: (_) => const BusTicketScanPage()),
                ),
                icon: const Icon(Icons.qr_code_scanner),
                label: const Text('Scanner un billet'),
              ),
              OutlinedButton(onPressed: _busy ? null : _addRoute, child: const Text('Ajouter un trajet')),
              OutlinedButton(onPressed: _busy ? null : _addBus, child: const Text('Ajouter un car')),
            ]),
            const SizedBox(height: 12),
            const Text('Départs', style: TextStyle(fontWeight: FontWeight.w700)),
            if (trips.isEmpty) const Text('Aucun départ publié.'),
            for (final t in trips)
              Card(
                child: ListTile(
                  onTap: () => _showBookings(t),
                  title: Text('${t['from']} → ${t['to']}'),
                  subtitle: Text('${_dateText(t['departure_at'])} • ${transportStatusLabel('${t['status']}')}\n'
                      '${t['booked']}/${t['seats'] ?? '?'} places • ${fcfaText(t['price'])} • '
                      'à encaisser : ${fcfaText(t['to_collect'])}'),
                  isThreeLine: true,
                  trailing: _TripStatusMenu(
                    status: '${t['status']}',
                    onSelected: repo == null
                        ? null
                        : (s) => _run(() => repo.updateTrip('${t['id']}', s), 'Départ mis à jour.'),
                  ),
                ),
              ),
            const SizedBox(height: 12),
            Text('Trajets : ${routes.isEmpty ? 'aucun' : routes.map((r) => '${r['from']} → ${r['to']}').join(', ')}'),
            Text('Cars : ${buses.isEmpty ? 'aucun' : buses.map((b) => '${b['registration']} (${b['seat_count']} places)').join(', ')}'),
          ],
        );
      },
    );
  }
}

String _dateText(Object? raw) {
  final d = DateTime.tryParse('$raw')?.toLocal();
  if (d == null) return '';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}/${two(d.month)} à ${two(d.hour)}h${two(d.minute)}';
}

class _TripStatusMenu extends StatelessWidget {
  const _TripStatusMenu({required this.status, required this.onSelected});

  final String status;
  final void Function(String)? onSelected;

  @override
  Widget build(BuildContext context) {
    final options = switch (status) {
      'SCHEDULED' => const [('BOARDING', 'Ouvrir l’embarquement'), ('CANCELLED', 'Annuler le départ')],
      'BOARDING' => const [('DEPARTED', 'Le car est parti'), ('CANCELLED', 'Annuler le départ')],
      'DEPARTED' => const [('ARRIVED', 'Le car est arrivé')],
      _ => const <(String, String)>[],
    };
    if (options.isEmpty || onSelected == null) return const SizedBox.shrink();
    return PopupMenuButton<String>(
      onSelected: onSelected,
      itemBuilder: (_) => [for (final (value, label) in options) PopupMenuItem(value: value, child: Text(label))],
    );
  }
}

class _TripBookingsSheet extends StatefulWidget {
  const _TripBookingsSheet({required this.repo, required this.trip});

  final TransportAgentRepository repo;
  final Map<String, dynamic> trip;

  @override
  State<_TripBookingsSheet> createState() => _TripBookingsSheetState();
}

class _TripBookingsSheetState extends State<_TripBookingsSheet> {
  late Future<List<Map<String, dynamic>>> _future = widget.repo.tripBookings('${widget.trip['id']}');
  bool _busy = false;

  Future<void> _markPaid(String id) async {
    setState(() => _busy = true);
    try {
      await widget.repo.markBookingPaid(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Payé : les billets sont prêts.')));
      setState(() => _future = widget.repo.tripBookings('${widget.trip['id']}'));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(transportErrorMessage(error))));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.of(context).size.height * 0.7,
      child: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (!snapshot.hasData) {
            return snapshot.hasError
                ? Center(child: Text(transportErrorMessage(snapshot.error!)))
                : const Center(child: CircularProgressIndicator());
          }
          final rows = snapshot.data!;
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
            children: [
              Text('${widget.trip['from']} → ${widget.trip['to']} • ${_dateText(widget.trip['departure_at'])}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              if (rows.isEmpty) const Padding(padding: EdgeInsets.only(top: 12), child: Text('Aucune réservation.')),
              for (final b in rows)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text('${b['customer_name']} • ${countText(b['quantity'], 'place(s)')}'),
                  subtitle: Text('${transportStatusLabel('${b['status']}')} • ${fcfaText(b['total_amount'])}'
                      '${(b['tickets'] ?? 0) == 0 ? '' : ' • ${b['checked_in']}/${countText(b['tickets'], 'scanné(s)')}'}'),
                  leading: b['customer_phone'] == null
                      ? null
                      : IconButton(
                          icon: const Icon(Icons.phone),
                          onPressed: () => launchUrl(Uri(scheme: 'tel', path: '${b['customer_phone']}')),
                        ),
                  trailing: b['status'] == 'RESERVED'
                      ? FilledButton(
                          onPressed: _busy ? null : () => _markPaid('${b['id']}'),
                          child: const Text('Payé'),
                        )
                      : null,
                ),
            ],
          );
        },
      ),
    );
  }
}

class _TripDialog extends StatefulWidget {
  const _TripDialog({required this.routes, required this.buses});

  final List<Map<String, dynamic>> routes;
  final List<Map<String, dynamic>> buses;

  @override
  State<_TripDialog> createState() => _TripDialogState();
}

class _TripDialogState extends State<_TripDialog> {
  String? _route;
  String? _bus;
  DateTime? _when;

  Future<void> _pick() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      firstDate: now,
      lastDate: now.add(const Duration(days: 180)),
      initialDate: now,
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(context: context, initialTime: const TimeOfDay(hour: 7, minute: 0));
    if (time == null || !mounted) return;
    setState(() => _when = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  @override
  Widget build(BuildContext context) {
    final ready = _route != null && _bus != null && _when != null && _when!.isAfter(DateTime.now());
    return AlertDialog(
      title: const Text('Publier un départ'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _route,
            decoration: const InputDecoration(labelText: 'Trajet'),
            items: [
              for (final r in widget.routes)
                DropdownMenuItem(value: '${r['id']}', child: Text('${r['from']} → ${r['to']} (${fcfaText(r['price'])})')),
            ],
            onChanged: (v) => setState(() => _route = v),
          ),
          DropdownButtonFormField<String>(
            initialValue: _bus,
            decoration: const InputDecoration(labelText: 'Car'),
            items: [
              for (final b in widget.buses)
                DropdownMenuItem(value: '${b['id']}', child: Text('${b['registration']} (${b['seat_count']} places)')),
            ],
            onChanged: (v) => setState(() => _bus = v),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _pick,
            icon: const Icon(Icons.event),
            label: Text(_when == null ? 'Date et heure de départ' : _dateText(_when!.toIso8601String())),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready ? () => Navigator.pop(context, (_route!, _bus!, _when!)) : null,
          child: const Text('Publier'),
        ),
      ],
    );
  }
}

/// Petit formulaire texte : renvoie les valeurs dans l'ordre des champs.
class _TextFormDialog extends StatefulWidget {
  const _TextFormDialog({required this.title, required this.fields, this.numeric = const {}, this.required = const {}});

  final String title;
  final List<String> fields;
  final Set<int> numeric;
  final Set<int> required;

  @override
  State<_TextFormDialog> createState() => _TextFormDialogState();
}

class _TextFormDialogState extends State<_TextFormDialog> {
  late final List<TextEditingController> _c = [for (final _ in widget.fields) TextEditingController()];

  @override
  void dispose() {
    for (final c in _c) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ready = widget.required.every((i) => _c[i].text.trim().isNotEmpty);
    return AlertDialog(
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < widget.fields.length; i++)
              TextField(
                controller: _c[i],
                keyboardType: widget.numeric.contains(i) ? TextInputType.number : TextInputType.text,
                decoration: InputDecoration(labelText: widget.fields[i]),
                onChanged: (_) => setState(() {}),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Annuler')),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(context, [
                    for (var i = 0; i < _c.length; i++)
                      widget.numeric.contains(i) ? _c[i].text.replaceAll(' ', '').trim() : _c[i].text.trim(),
                  ])
              : null,
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }
}
