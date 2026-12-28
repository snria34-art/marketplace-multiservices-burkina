import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../data/mechanic_repository.dart';
import '../../../core/format/fcfa_text.dart';
import '../../../core/format/error_text.dart';
import '../../../core/format/status_text.dart';
import 'package:go_router/go_router.dart';

final mechanicRepositoryProvider = Provider<MechanicRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : MechanicRepository(client);
});

class MechanicsPage extends ConsumerStatefulWidget {
  const MechanicsPage({super.key});

  @override
  ConsumerState<MechanicsPage> createState() => _MechanicsPageState();
}

class _MechanicsPageState extends ConsumerState<MechanicsPage> {
  late Future<List<Map<String, dynamic>>> _mechanicsFuture;
  late Future<List<Map<String, dynamic>>> _quotesFuture;
  late Future<bool> _isMechanicFuture;

  /// Dernière demande tapée et pas encore envoyée (gardée si l'envoi échoue).
  Map<String, String>? _requestDraft;

  @override
  void initState() {
    super.initState();
    _mechanicsFuture = _loadMechanics();
    _quotesFuture = _loadQuotes();
    _isMechanicFuture = _loadOwnMechanic();
  }

  Future<List<Map<String, dynamic>>> _loadMechanics() {
    return ref.read(mechanicRepositoryProvider)?.mechanics() ??
        Future.value(const []);
  }

  Future<bool> _loadOwnMechanic() async {
    final client = ref.read(supabaseProvider);
    final user = client?.auth.currentUser;
    if (client == null || user == null) return false;
    // Lecture par une fonction du serveur : le mécanicien voit sa fiche même
    // tant qu'elle n'est pas encore validée.
    final row = await client.rpc('my_mechanic_profile');
    return row is Map && row['id'] != null;
  }

  Future<void> _manageAvailability() async {
    final canManage = await _loadOwnMechanic();
    if (!mounted) return;
    if (!canManage) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Aucun profil mécanicien lié à ce compte.')),
      );
      return;
    }

    final status = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        title: const Text('Ma disponibilité'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'AVAILABLE'),
            child: const Text('Disponible maintenant'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'IN_10_MIN'),
            child: const Text('Disponible dans 10 min'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'IN_20_MIN'),
            child: const Text('Disponible dans 20 min'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'IN_30_MIN'),
            child: const Text('Disponible dans 30 min'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, 'UNAVAILABLE'),
            child: const Text('Indisponible'),
          ),
        ],
      ),
    );

    if (!mounted || status == null) return;

    try {
      final client = ref.read(supabaseProvider);
      await client?.rpc(
        'set_mechanic_availability',
        params: {
          'p_status': status,
          'p_starts_at': DateTime.now().toUtc().toIso8601String(),
          'p_ends_at': null,
        },
      );

      if (!mounted) return;
      final vacation = await showDateRangePicker(
        context: context,
        firstDate: DateTime.now(),
        lastDate: DateTime.now().add(const Duration(days: 730)),
        helpText: 'Programmer un congé (facultatif)',
      );

      if (vacation != null && mounted) {
        final reasonController = TextEditingController();
        final reason = await showDialog<String>(
          context: context,
          builder: (dialogContext) {
            return AlertDialog(
              title: const Text('Période de congé'),
              content: TextField(
                controller: reasonController,
                decoration: const InputDecoration(
                  labelText: 'Motif (facultatif)',
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Annuler'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(
                    dialogContext,
                    reasonController.text.trim(),
                  ),
                  child: const Text('Enregistrer'),
                ),
              ],
            );
          },
        );

        reasonController.dispose();
        if (!mounted) return;

        if (reason != null) {
          await client?.rpc(
            'schedule_mechanic_time_off',
            params: {
              'p_starts_at': DateTime(
                vacation.start.year,
                vacation.start.month,
                vacation.start.day,
              ).toUtc().toIso8601String(),
              'p_ends_at': DateTime(
                vacation.end.year,
                vacation.end.month,
                vacation.end.day,
                23,
                59,
                59,
              ).toUtc().toIso8601String(),
              'p_reason': reason,
            },
          );
        }
      }

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Disponibilité mise à jour.')),
      );
      setState(() {
        _mechanicsFuture = _loadMechanics();
      });
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Mise à jour refusée. ${friendlyError(error)}')),
      );
    }
  }

  Future<List<Map<String, dynamic>>> _loadQuotes() {
    final client = ref.read(supabaseProvider);
    if (client?.auth.currentUser == null) return Future.value(const []);
    return ref.read(mechanicRepositoryProvider)?.myQuotes() ??
        Future.value(const []);
  }

  Future<void> _request() async {
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (_) => _MechanicRequestDialog(initial: _requestDraft),
    );

    if (!mounted || result == null) return;
    // Gardée tant que la demande n'est pas partie (GPS refusé, réseau...).
    _requestDraft = result;

    try {
      final pos = await DeviceLocationService.current();
      if (!mounted) return;
      final repo = ref.read(mechanicRepositoryProvider);
      if (repo == null) return;

      final id = await repo.createRequest(
        vehicleType: result['vehicle_type']!,
        problemType: result['problem_type']!,
        description: result['description'],
        latitude: pos.latitude,
        longitude: pos.longitude,
      );

      if (!mounted) return;

      _requestDraft = null;
      setState(() => _quotesFuture = _loadQuotes());

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            id.isEmpty
                ? 'Demande envoyée.'
                : 'Demande envoyée. Les devis des mécaniciens apparaîtront ci-dessous.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Impossible d’envoyer la demande. ${friendlyError(error)} '
            'Votre texte est gardé pour le prochain essai.',
          ),
        ),
      );
    }
  }

  Future<void> _accept(String quoteId) async {
    final repo = ref.read(mechanicRepositoryProvider);
    if (repo == null) return;

    try {
      await repo.acceptQuote(quoteId);
      if (!mounted) return;
      setState(() => _quotesFuture = _loadQuotes());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Devis indisponible. ${friendlyError(error)}')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Mécaniciens'),
        actions: [
          IconButton(
            onPressed: _request,
            icon: const Icon(Icons.car_repair_outlined),
            tooltip: 'Demander un mécanicien',
          ),
          FutureBuilder<bool>(
            future: _isMechanicFuture,
            builder: (context, snapshot) {
              if (snapshot.data != true) return const SizedBox.shrink();
              return IconButton(
                onPressed: _manageAvailability,
                icon: const Icon(Icons.schedule_outlined),
                tooltip: 'Gérer ma disponibilité',
              );
            },
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          Text(
            'Mécaniciens disponibles',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _mechanicsFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }

              if (ref.read(supabaseProvider)?.auth.currentUser == null) {
                return Row(
                  children: [
                    const Expanded(child: Text('Connectez-vous pour voir les mécaniciens.')),
                    TextButton(
                      onPressed: () => context.push('/auth?from=%2Fmechanics'),
                      child: const Text('Se connecter'),
                    ),
                  ],
                );
              }
              if (snapshot.hasError) {
                return Text('Liste indisponible. ${friendlyError(snapshot.error)}');
              }
              final items =
                  snapshot.data ?? const <Map<String, dynamic>>[];

              if (items.isEmpty) {
                return const Text('Aucun mécanicien vérifié disponible.');
              }

              return Column(
                children: items.map((mechanic) {
                  final raw = mechanic['mechanic_availability'];
                  final availability =
                      raw is List && raw.isNotEmpty
                          ? Map<String, dynamic>.from(raw.first as Map)
                          : null;

                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(
                        child: Icon(Icons.build_outlined),
                      ),
                      title: Text(
                        mechanic['display_name']?.toString() ?? 'Mécanicien',
                      ),
                      subtitle: Text(
                        '${_availabilityLabel(
                          availability?['status']?.toString(),
                        )}${mechanic['service_radius_km'] == null ? '' : '\nRayon : ${mechanic['service_radius_km']} km'}',
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 18),
          Text(
            'Mes devis',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          FutureBuilder<List<Map<String, dynamic>>>(
            future: _quotesFuture,
            builder: (context, snapshot) {
              final quotes =
                  snapshot.data ?? const <Map<String, dynamic>>[];

              if (quotes.isEmpty) {
                return const Text('Aucun devis reçu.');
              }

              return Column(
                children: quotes.map((quote) {
                  final mechanic = quote['mechanics'] is Map
                      ? Map<String, dynamic>.from(
                          quote['mechanics'] as Map,
                        )
                      : const <String, dynamic>{};

                  final expiresAt = DateTime.tryParse(
                    quote['expires_at']?.toString() ?? '',
                  );
                  final expired = expiresAt != null &&
                      !expiresAt.isAfter(DateTime.now());
                  final statusText = expired && quote['status'] == 'PENDING'
                      ? 'Expiré'
                      : quoteStatusLabel(quote['status']);

                  return Card(
                    child: ListTile(
                      title: Text(
                        mechanic['display_name']?.toString() ?? 'Mécanicien',
                      ),
                      subtitle: Text(
                        '${quote['diagnosis']?.toString() ?? ''}\n${fcfaText(quote['amount'])} • $statusText',
                      ),
                      // Un devis expiré ne peut plus être accepté.
                      trailing: quote['status'] == 'PENDING' && !expired
                          ? FilledButton(
                              onPressed: () =>
                                  _accept(quote['id'].toString()),
                              child: const Text('Accepter'),
                            )
                          : null,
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

  String _availabilityLabel(String? value) {
    switch (value) {
      case 'AVAILABLE':
        return 'Disponible maintenant';
      case 'IN_10_MIN':
        return 'Disponible dans 10 min';
      case 'IN_20_MIN':
        return 'Disponible dans 20 min';
      case 'IN_30_MIN':
        return 'Disponible dans 30 min';
      case 'UNAVAILABLE':
        return 'Indisponible';
      default:
        return 'Indisponible';
    }
  }
}

class _MechanicRequestDialog extends StatefulWidget {
  const _MechanicRequestDialog({this.initial});

  /// Réponses déjà tapées lors d'un essai précédent.
  final Map<String, String>? initial;

  @override
  State<_MechanicRequestDialog> createState() =>
      _MechanicRequestDialogState();
}

class _MechanicRequestDialogState extends State<_MechanicRequestDialog> {
  late String _vehicle = widget.initial?['vehicle_type'] ?? 'CAR';
  late final _problem =
      TextEditingController(text: widget.initial?['problem_type'] ?? '');
  late final _description =
      TextEditingController(text: widget.initial?['description'] ?? '');
  String? _problemError;

  @override
  void dispose() {
    _problem.dispose();
    _description.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Demander un mécanicien'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _vehicle,
            decoration: const InputDecoration(labelText: 'Véhicule'),
            items: const [
              DropdownMenuItem(value: 'CAR', child: Text('Voiture')),
              DropdownMenuItem(
                value: 'MOTORCYCLE',
                child: Text('Moto'),
              ),
              DropdownMenuItem(
                value: 'BICYCLE',
                child: Text('Vélo'),
              ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _vehicle = value);
            },
          ),
          TextField(
            controller: _problem,
            onChanged: (_) {
              if (_problemError != null) setState(() => _problemError = null);
            },
            decoration: InputDecoration(
              labelText: 'Problème',
              hintText: 'Pneu crevé, plus d’essence…',
              errorText: _problemError,
            ),
          ),
          TextField(
            controller: _description,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Détails',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Annuler'),
        ),
        FilledButton(
          onPressed: () {
            if (_problem.text.trim().isEmpty) {
              setState(() => _problemError = 'Dites quel est le problème.');
              return;
            }
            Navigator.pop(
              context,
              {
                'vehicle_type': _vehicle,
                'problem_type': _problem.text.trim(),
                'description': _description.text.trim(),
              },
            );
          },
          child: const Text('Envoyer'),
        ),
      ],
    );
  }
}
