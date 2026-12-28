import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/repository_providers.dart';
import '../data/transport_repository.dart';
import '../../../core/format/fcfa_text.dart';
import '../../delivery/qr_code_view.dart';
import '../../transport_agents/data/transport_agent_repository.dart';
import '../../transport_agents/presentation/bus_ticket_scan_page.dart' show busTicketQrPrefix;
import '../../transport_agents/transport_agent_labels.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/date_text.dart';
import 'package:go_router/go_router.dart';
import '../../../core/format/status_text.dart';

final transportRepositoryProvider = Provider<TransportRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : TransportRepository(client);
});

class TransportPage extends ConsumerStatefulWidget {
  const TransportPage({super.key});

  @override
  ConsumerState<TransportPage> createState() => _TransportPageState();
}

class _TransportPageState extends ConsumerState<TransportPage> {
  late Future<List<Map<String, dynamic>>> _tripsFuture;
  late Future<List<Map<String, dynamic>>> _ticketsFuture;
  late Future<List<Map<String, dynamic>>> _bookingsFuture;

  @override
  void initState() {
    super.initState();
    _tripsFuture = _loadTrips();
    _ticketsFuture = _loadTickets();
    _bookingsFuture = _loadBookings();
  }

  Future<List<Map<String, dynamic>>> _loadBookings() {
    final repo = ref.read(transportRepositoryProvider);
    if (repo == null || ref.read(supabaseProvider)?.auth.currentUser == null) {
      return Future.value(const []);
    }
    return repo.myBookings();
  }

  Future<void> _cancelBooking(String id) async {
    final repo = ref.read(transportAgentRepositoryProvider);
    if (repo == null) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Annuler cette réservation ?'),
        content: const Text('Votre place sera libérée pour un autre voyageur.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Garder')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Annuler la réservation')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    try {
      await repo.cancelBusBooking(id);
      if (!mounted) return;
      setState(() => _bookingsFuture = _loadBookings());
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Réservation annulée.')));
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(transportErrorMessage(error))));
    }
  }

  void _showTicket(Map<String, dynamic> ticket) {
    final id = '${ticket['id']}';
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(ticket['passenger_name']?.toString() ?? 'Billet'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrCodeView(data: '$busTicketQrPrefix$id'),
            const SizedBox(height: 8),
            SelectableText(id, style: const TextStyle(fontSize: 11)),
            const SizedBox(height: 4),
            const Text('Montrez ce code à l’embarquement.'),
          ],
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Fermer'))],
      ),
    );
  }

  Future<List<Map<String, dynamic>>> _loadTrips() {
    return ref.read(transportRepositoryProvider)?.upcoming() ??
        Future.value(const []);
  }

  Future<List<Map<String, dynamic>>> _loadTickets() {
    final repo = ref.read(transportRepositoryProvider);
    if (repo == null || ref.read(supabaseProvider)?.auth.currentUser == null) {
      return Future.value(const []);
    }
    return repo.myTickets();
  }

  Future<void> _reserve(Map<String, dynamic> trip) async {
    // Visiteur : se connecter d'abord (la réservation exige un compte).
    if (ref.read(supabaseProvider)?.auth.currentUser == null) {
      context.push('/auth?from=%2Ftransport');
      return;
    }
    final controller = TextEditingController();

    final passenger = await showDialog<String>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Réserver un billet'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'Nom du passager',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                Navigator.pop(context, controller.text.trim());
              }
            },
            child: const Text('Réserver'),
          ),
        ],
      ),
    );

    controller.dispose();

    if (!mounted || passenger == null) return;

    final repo = ref.read(transportRepositoryProvider);
    if (repo == null) return;

    try {
      final booking = await repo.reserve(
        tripId: trip['id'].toString(),
        passengerName: passenger,
      );

      if (!mounted) return;

      setState(() {
        _ticketsFuture = _loadTickets();
        _bookingsFuture = _loadBookings();
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            booking.isEmpty
                ? 'Réservation créée.'
                : 'Place réservée. Payez au guichet de la compagnie pour recevoir votre billet.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Réservation impossible. ${friendlyError(error)}'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Transport')),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text(
            'Départs disponibles',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _tripsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              if (snapshot.hasError) {
                return _LoadError(
                  text: 'Impossible de charger les départs. ${friendlyError(snapshot.error)}',
                  onRetry: () => setState(() => _tripsFuture = _loadTrips()),
                );
              }

              final trips =
                  snapshot.data ?? const <Map<String, dynamic>>[];

              if (trips.isEmpty) {
                return const Text('Aucun départ disponible.');
              }

              return Column(
                children: trips.map((trip) {
                  final route = trip['transport_routes'] is Map
                      ? Map<String, dynamic>.from(
                          trip['transport_routes'] as Map,
                        )
                      : const <String, dynamic>{};
                  final company = route['transport_companies'] is Map
                      ? Map<String, dynamic>.from(
                          route['transport_companies'] as Map,
                        )
                      : const <String, dynamic>{};
                  final departure = route['departure'] is Map
                      ? Map<String, dynamic>.from(route['departure'] as Map)
                      : const <String, dynamic>{};
                  final arrival = route['arrival'] is Map
                      ? Map<String, dynamic>.from(route['arrival'] as Map)
                      : const <String, dynamic>{};

                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.directions_bus_outlined),
                      ),
                      title: Text(
                        '${departure['name']?.toString() ?? '?'} → ${arrival['name']?.toString() ?? '?'}',
                      ),
                      subtitle: Text(
                        '${company['name']?.toString() ?? 'Compagnie'}\nDépart : ${frDateTime(trip['departure_at'])}\nPrix : ${fcfaText(trip['price'])}',
                      ),
                      trailing: FilledButton(
                        onPressed: () => _reserve(trip),
                        child: const Text('Choisir'),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            'Mes réservations',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _bookingsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _LoadError(
                  text: 'Impossible de charger vos réservations. ${friendlyError(snapshot.error)}',
                  onRetry: () => setState(() => _bookingsFuture = _loadBookings()),
                );
              }
              final bookings = snapshot.data ?? const <Map<String, dynamic>>[];
              if (bookings.isEmpty) return const Text('Aucune réservation.');
              return Column(
                children: [
                  for (final b in bookings)
                    Card(
                      child: ListTile(
                        leading: const Icon(Icons.event_seat_outlined),
                        title: Text('${countText(b['quantity'], 'place(s)')} • ${fcfaText(b['total_amount'])}'),
                        subtitle: Text(_bookingDetails(b)),
                        trailing: b['status'] == 'RESERVED'
                            ? TextButton(
                                onPressed: () => _cancelBooking('${b['id']}'),
                                child: const Text('Annuler'),
                              )
                            : null,
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            'Mes billets',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _ticketsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              if (snapshot.hasError) {
                return _LoadError(
                  text: 'Impossible de charger vos billets. ${friendlyError(snapshot.error)}',
                  onRetry: () => setState(() => _ticketsFuture = _loadTickets()),
                );
              }
              final tickets =
                  snapshot.data ?? const <Map<String, dynamic>>[];

              if (tickets.isEmpty) {
                return const Text('Aucun billet.');
              }

              return Column(
                children: tickets.map((ticket) {
                  return Card(
                    child: ListTile(
                      leading: const Icon(Icons.confirmation_number_outlined),
                      title: Text(
                        ticket['passenger_name']?.toString() ?? 'Passager',
                      ),
                      subtitle: Text(
                        'État : ${transportStatusLabel(ticket['status']?.toString())}',
                      ),
                      trailing: const Icon(Icons.qr_code_2),
                      onTap: () => _showTicket(ticket),
                    ),
                  );
                }).toList(),
              );
            },
          ),
        ],
      ),
    );
  }
}

Map<String, dynamic> _asMap(Object? value) =>
    value is Map ? Map<String, dynamic>.from(value) : const <String, dynamic>{};

/// « Ouaga → Bobo · 19/12/2026 à 07 h 30 » puis l'état de la réservation.
String _bookingDetails(Map<String, dynamic> booking) {
  final trip = _asMap(booking['transport_trips']);
  final route = _asMap(trip['transport_routes']);
  final from = _asMap(route['departure'])['name']?.toString() ?? '';
  final to = _asMap(route['arrival'])['name']?.toString() ?? '';
  final company = _asMap(route['transport_companies'])['name']?.toString() ?? '';
  final date = frDateTime(trip['departure_at']);
  final lines = <String>[
    if (from.isNotEmpty || to.isNotEmpty)
      '${from.isEmpty ? '?' : from} → ${to.isEmpty ? '?' : to}',
    if (company.isNotEmpty) company,
    if (date.isNotEmpty) 'Départ : $date',
    transportStatusLabel(booking['status']?.toString()),
  ];
  return lines.join('\n');
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.text, required this.onRetry});

  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(text),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: onRetry,
          icon: const Icon(Icons.refresh),
          label: const Text('Réessayer'),
        ),
      ],
    );
  }
}
