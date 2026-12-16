import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/location/device_location_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../../checkout/presentation/delivery_qr_scanner_page.dart';
import '../data/courier_repository.dart';
import 'available_missions_sheet.dart';
import 'address_photos_button.dart';
import 'courier_company_section.dart';
import 'courier_labels.dart';
import 'courier_map.dart';

final courierRepositoryProvider = Provider<CourierRepository?>((ref) {
  final client = ref.watch(supabaseProvider);
  return client == null ? null : CourierRepository(client);
});

class CourierPage extends ConsumerStatefulWidget {
  const CourierPage({super.key});

  @override
  ConsumerState<CourierPage> createState() => _CourierPageState();
}

class _CourierPageState extends ConsumerState<CourierPage> {
  late Future<List<Map<String, dynamic>>> _future;
  StreamSubscription<Position>? _locationSubscription;
  bool _sharingLocation = false;

  /// Montant à encaisser (paiement à la livraison), par colis.
  Map<String, num> _cashToCollect = const {};
  bool _locationStarting = false;
  LatLng? _me;
  bool _locatingMe = false;
  bool _locationInFlight = false;
  bool _locationErrorShown = false;
  bool _busy = false;
  bool _offline = false;
  List<Map<String, dynamic>>? _last;
  DateTime? _lastAt;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    _future = _load();
    // Actualisation douce : les missions confiées par l'équipe apparaissent seules.
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || _busy) return;
      setState(() => _future = _load());
    });
  }

  Future<List<Map<String, dynamic>>> _load() async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) return const [];
    try {
      final items = await repo.assignments();
      _last = items;
      _lastAt = DateTime.now();
      _offline = false;
      _loadCashToCollect(items);
      return items;
    } catch (_) {
      // Sans réseau : on garde la dernière liste connue.
      final cached = _last;
      if (cached == null) rethrow;
      _offline = true;
      return cached;
    }
  }

  Future<void> _loadCashToCollect(List<Map<String, dynamic>> items) async {
    final ids = [for (final i in items) if (i['package_id'] != null) '${i['package_id']}'];
    if (ids.isEmpty) return;
    try {
      final r = await ref.read(supabaseProvider)?.rpc('courier_cash_to_collect', params: {'p_package_ids': ids});
      if (r is Map && mounted) {
        setState(() => _cashToCollect = {
              for (final e in r.entries) '${e.key}': num.tryParse('${e.value}') ?? 0,
            });
      }
    } catch (_) {}
  }

  Future<void> _toggleLocation() async {
    if (_sharingLocation) {
      await _stopLocation(
        message: 'Le partage de votre position est arrêté.',
      );
      return;
    }

    if (_locationStarting) return;
    setState(() => _locationStarting = true);

    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) {
      _showLocationMessage('Service de livraison indisponible.');
      if (mounted) setState(() => _locationStarting = false);
      return;
    }

    try {
      final assignments = await repo.assignments();
      if (!mounted) return;
      if (assignments.isEmpty) {
        _showLocationMessage(
          'Aucune mission active : la position ne peut pas être partagée.',
        );
        return;
      }

      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Partager votre position'),
          content: const Text(
            'Pendant une mission active, votre position GPS sera transmise '
            'régulièrement pour permettre au client de suivre la livraison. '
            'Le suivi peut continuer lorsque l’application est en arrière-plan. '
            'Pour cela, le téléphone demandera l’autorisation de localisation '
            '« Toujours » ou « Autoriser tout le temps ». Android affiche une '
            'notification persistante. Vous pouvez arrêter le partage à tout '
            'moment ; il s’arrête aussi quand vous n’avez plus de mission active.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Pas maintenant'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Autoriser le suivi'),
            ),
          ],
        ),
      );
      if (!mounted || accepted != true) return;

      await DeviceLocationService.ensureBackgroundTrackingPermission();
      if (!mounted) return;

      setState(() {
        _sharingLocation = true;
        _locationErrorShown = false;
      });

      _locationSubscription = DeviceLocationService.positionStream().listen(
        (position) => unawaited(_recordLocation(position)),
        onError: (Object error) {
          unawaited(
            _stopLocation(
              message:
                  'Le GPS a interrompu le suivi. Réactivez-le pour reprendre '
                  'la transmission de position.',
            ),
          );
        },
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Localisation indisponible : $error'),
          action: SnackBarAction(
            label: 'Paramètres',
            onPressed: () async {
              await Geolocator.openAppSettings();
            },
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _locationStarting = false);
    }
  }

  Future<void> _recordLocation(Position position) async {
    if (mounted) setState(() => _me = LatLng(position.latitude, position.longitude));
    if (!_sharingLocation || _locationInFlight) return;

    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) {
      await _stopLocation(
        message: 'Le service de livraison est indisponible.',
      );
      return;
    }

    _locationInFlight = true;
    try {
      await repo.recordLocation(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracy: position.accuracy,
      );
      _locationErrorShown = false;
    } catch (error) {
      if (error.toString().contains('active_courier_assignment_required')) {
        await _stopLocation(
          message:
              'Votre mission est terminée ou annulée. Le partage GPS est arrêté.',
        );
      } else if (!_locationErrorShown && mounted) {
        _locationErrorShown = true;
        _showLocationMessage(
          'Position non transmise. Vérifiez votre connexion ; le suivi '
          'reprendra à la prochaine mesure GPS.',
        );
      }
    } finally {
      _locationInFlight = false;
    }
  }

  Future<void> _stopLocation({String? message}) async {
    final subscription = _locationSubscription;
    _locationSubscription = null;
    await subscription?.cancel();

    if (!mounted) return;
    if (_sharingLocation) {
      setState(() => _sharingLocation = false);
    }
    if (message != null) _showLocationMessage(message);
  }

  void _showLocationMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<bool> _confirmEvidenceCapture(String message) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Photo obligatoire du colis'),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Continuer'),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<Map<String, bool>?> _confirmPhotoPrivacy() async {
    return showDialog<Map<String, bool>>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Vérifier la confidentialité'),
        content: const Text(
          'Si un visage apparaît, remettez le téléphone au client pour qu’il confirme lui-même son accord. Sans accord, reprenez la photo sans visage.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Reprendre la photo'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'person_visible': false,
              'person_consent': false,
            }),
            child: const Text('Aucun visage visible'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, {
              'person_visible': true,
              'person_consent': true,
            }),
            child: const Text('Le client accepte la photo'),
          ),
        ],
      ),
    );
  }

  Future<void> _openDirections({
    required String address,
    String? latitude,
    String? longitude,
  }) async {
    final lat = double.tryParse(latitude ?? '');
    final lon = double.tryParse(longitude ?? '');
    final destination = address.trim();

    if ((lat == null || lon == null) && destination.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Adresse ou coordonnées indisponibles.')),
      );
      return;
    }

    final uri = lat != null && lon != null
        ? Uri.https('www.google.com', '/maps/dir/', {
            'api': '1',
            'destination': '$lat,$lon',
          })
        : Uri.https('www.google.com', '/maps/search/', {
            'api': '1',
            'query': destination,
          });

    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible d’ouvrir l’itinéraire.')),
      );
    }
  }

  Future<void> _action(
    Map<String, dynamic> assignment,
    String action,
  ) async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null || _busy) return;
    final confirmTitle = switch (action) {
      'accept' => 'Accepter cette mission ?',
      'pickup' => 'Récupérer ce colis ?',
      'start' => 'Démarrer la livraison ?',
      _ => 'Livrer ce colis ?',
    };
    final okRoute = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(confirmTitle),
        content: Text(missionRouteSummary(assignment)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Retour'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
    if (okRoute != true || !mounted) return;
    setState(() => _busy = true);

    try {
      final packageId = assignment['package_id'].toString();
      if (action == 'accept') {
        await repo.accept(assignment['id'].toString());
      } else if (action == 'pickup') {
        final pickupEvidenceConfirmed = await _confirmEvidenceCapture(
          'Photographiez uniquement l’article remis par le vendeur. Évitez tout visage et toute donnée personnelle.',
        );
        if (!mounted || !pickupEvidenceConfirmed) return;
        final photo = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 75,
          maxWidth: 1600,
        );
        if (!mounted || photo == null) return;
        await repo.uploadEvidence(
          packageId: packageId,
          file: photo,
          evidenceType: 'PICKUP',
        );
        if (!mounted) return;
        var confirmed = false;
        while (!confirmed) {
          final code = await _askCode('Code de retrait (donné par le vendeur)', 4);
          if (!mounted || code == null) return;
          confirmed = await repo.confirmPickup(packageId: packageId, pickupCode: code);
          if (!mounted) return;
          if (!confirmed) _showWrongCode();
        }
      } else if (action == 'start') {
        await repo.start(packageId);
      } else if (action == 'deliver') {
        final deliveryEvidenceConfirmed = await _confirmEvidenceCapture(
          'Photographiez le colis déposé ou remis. Ne photographiez pas le visage du client sans son accord.',
        );
        if (!mounted || !deliveryEvidenceConfirmed) return;
        final photo = await ImagePicker().pickImage(
          source: ImageSource.camera,
          imageQuality: 75,
          maxWidth: 1600,
        );
        if (!mounted || photo == null) return;
        final privacy = await _confirmPhotoPrivacy();
        if (!mounted || privacy == null) return;
        await repo.uploadEvidence(
          packageId: packageId,
          file: photo,
          evidenceType: 'DELIVERY',
          personVisible: privacy['person_visible'] ?? false,
          personConsent: privacy['person_consent'] ?? false,
        );
        if (!mounted) return;
        final relay = await repo.relayFor(packageId);
        if (!mounted) return;
        if (relay != null) {
          await repo.dropAtRelay(packageId);
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Colis déposé au point relais ${relay['name']}. Le client est prévenu.')),
          );
        } else {
        var confirmed = false;
        while (!confirmed) {
          final code = await Navigator.of(context).push<String>(
            MaterialPageRoute(builder: (_) => const DeliveryQrScannerPage()),
          );
          if (!mounted || code == null) return;
          confirmed = await repo.confirmDelivery(packageId: packageId, deliveryCode: code);
          if (!mounted) return;
          if (!confirmed) _showWrongCode();
        }
        }
      }

      if (!mounted) return;
      final remainingAssignments = await repo.assignments();
      if (!mounted) return;

      if (remainingAssignments.isEmpty && _sharingLocation) {
        await _stopLocation(
          message:
              'Vous n’avez plus de mission active. Le partage GPS est arrêté.',
        );
      }
      if (!mounted) return;
      _last = remainingAssignments;
      _lastAt = DateTime.now();
      _offline = false;
      _loadCashToCollect(remainingAssignments);
      setState(() => _future = Future.value(remainingAssignments));

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mise à jour enregistrée.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(courierActionError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<String?> _askCode(String title, int length) async {
    final controller = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          keyboardType: TextInputType.number,
          maxLength: length,
          decoration: InputDecoration(
            labelText: 'Code à $length chiffres',
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.length == length && RegExp(r'^\d+$').hasMatch(value)) {
                Navigator.pop(dialogContext, value);
              }
            },
            child: const Text('Confirmer'),
          ),
        ],
      ),
    );
    controller.dispose();
    return result;
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _locationSubscription?.cancel();
    super.dispose();
  }

  void _showWrongCode() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Code incorrect. Après 5 essais faux, le code est bloqué 30 minutes.',
        ),
      ),
    );
  }

  /// Affiche la position du livreur sur la carte (sans la transmettre au client).
  Future<void> _locateMe() async {
    if (_locatingMe) return;
    setState(() => _locatingMe = true);
    try {
      final position = await DeviceLocationService.current();
      if (!mounted) return;
      setState(() => _me = LatLng(position.latitude, position.longitude));
    } catch (_) {
      _showLocationMessage('Position indisponible : activez le GPS et autorisez la localisation.');
    } finally {
      if (mounted) setState(() => _locatingMe = false);
    }
  }

  Future<void> _reportIssue(Map<String, dynamic> item) async {
    final packageId = item['package_id']?.toString();
    if (packageId == null) return;
    String reason = 'CUSTOMER_ABSENT';
    final note = TextEditingController();
    final send = await showDialog<bool>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: const Text('Livraison impossible'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final e in deliveryIssueReasons.entries)
                  ListTile(
                    dense: true,
                    leading: Icon(reason == e.key
                        ? Icons.radio_button_checked
                        : Icons.radio_button_unchecked),
                    title: Text(e.value),
                    onTap: () => setLocal(() => reason = e.key),
                  ),
                TextField(
                  controller: note,
                  maxLength: 500,
                  minLines: 1,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Précision (facultatif)',
                  ),
                ),
                const Text(
                  'Le client et l’équipe sont prévenus. Essayez d’abord de l’appeler.',
                  style: TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog, false),
              child: const Text('Annuler'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: const Text('Signaler'),
            ),
          ],
        ),
      ),
    );
    final text = note.text.trim();
    note.dispose();
    if (send != true || !mounted) return;
    try {
      await ref.read(supabaseProvider)?.rpc('courier_report_delivery_issue', params: {
        'p_package_id': packageId,
        'p_reason': reason,
        'p_note': text.isEmpty ? null : text,
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Problème signalé au client et à l’équipe.')),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(deliveryIssueError(error))),
      );
    }
  }

  Future<void> _call(String phone) async {
    final opened = await launchUrl(Uri(scheme: 'tel', path: phone));
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Impossible de lancer l’appel.')),
      );
    }
  }

  Future<void> _openMissions() async {
    final taken = await showAvailableMissions(context);
    if (!mounted || !taken) return;
    setState(() => _future = _load());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Espace livreur'),
        actions: [
          IconButton(
            tooltip: _locationStarting
                ? 'Activation du suivi GPS'
                : (_sharingLocation
                    ? 'Arrêter le partage de position'
                    : 'Partager ma position'),
            onPressed: _locationStarting ? null : _toggleLocation,
            icon: _locationStarting
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Icon(
                    _sharingLocation
                        ? Icons.location_on
                        : Icons.location_off_outlined,
                  ),
          ),
          IconButton(
            tooltip: 'Aide : service client',
            icon: const Icon(Icons.support_agent),
            onPressed: () => context.push('/messages'),
          ),
          IconButton(
            tooltip: 'Missions disponibles',
            icon: const Icon(Icons.add_task),
            onPressed: _openMissions,
          ),
          const AccountSessionActionButton(),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }

          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.wifi_off, size: 36),
                  const SizedBox(height: 8),
                  const Text('Chargement impossible. Vérifiez votre connexion.'),
                  TextButton(
                    onPressed: () => setState(() => _future = _load()),
                    child: const Text('Réessayer'),
                  ),
                ],
              ),
            );
          }

          final items =
              snapshot.data ?? const <Map<String, dynamic>>[];

          if (items.isEmpty) {
            return ListView(
              padding: const EdgeInsets.all(12),
              children: [
                if (_offline) _OfflineBanner(since: _lastAt),
                const _AvailabilityCard(),
                const _CourierRatingCard(),
                const _DeliveriesSummaryCard(),
                const CourierCompanySection(),
                const SizedBox(height: 24),
                const Center(child: Text('Aucune livraison en cours.')),
                const SizedBox(height: 12),
                Center(
                  child: FilledButton.icon(
                    onPressed: _openMissions,
                    icon: const Icon(Icons.add_task),
                    label: const Text('Voir les missions disponibles'),
                  ),
                ),
                const SizedBox(height: 16),
                const _CourierHistory(),
              ],
            );
          }

          final mapPoints = courierMapPoints(items);
          return RefreshIndicator(
            onRefresh: () async => setState(() => _future = _load()),
            child: ListView.separated(
            padding: const EdgeInsets.all(12),
            itemCount: items.length + 2,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (_, rawIndex) {
              if (rawIndex == items.length + 1) return const _CourierHistory();
              if (rawIndex == 0) {
                return Column(
                  children: [
                    if (_offline) _OfflineBanner(since: _lastAt),
                    const _AvailabilityCard(),
                    const _CourierRatingCard(),
                    const _DeliveriesSummaryCard(),
                    const CourierCompanySection(),
                    const SizedBox(height: 8),
                    CourierMapCard(
                      points: mapPoints,
                      me: _me,
                      locating: _locatingMe,
                      onLocateMe: _locateMe,
                    ),
                  ],
                );
              }
              final index = rawIndex - 1;
              final item = items[index];
              final status = item['status']?.toString();

              final shopAddress = item['shop_address']?.toString() ?? '';
              final shopPhone = item['shop_phone']?.toString() ?? '';
              final deliveryLine = item['delivery_address_line']?.toString() ?? '';
              final deliveryAddress =
                  deliveryPlaceLabel(item, withLine: true) == 'adresse du client'
                      ? deliveryLine
                      : deliveryPlaceLabel(item, withLine: true);
              final deliveryLatitude = item['delivery_latitude']?.toString() ?? '';
              final deliveryLongitude = item['delivery_longitude']?.toString() ?? '';
              final hasDeliveryDestination = deliveryAddress.isNotEmpty ||
                  (deliveryLatitude.isNotEmpty && deliveryLongitude.isNotEmpty);
              final recipientName = item['recipient_name']?.toString() ?? '';
              final recipientPhone = item['recipient_phone']?.toString() ?? '';

              return Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ListTile(
                        leading: CircleAvatar(
                          radius: 14,
                          child: Text('${index + 1}'),
                        ),
                        title: Text(
                          '${item['shop_name'] ?? 'Boutique'} · Colis ${shortPackageCode(item['package_id']?.toString())}',
                        ),
                        subtitle: Text(
                          '${courierStatusLabel(status)}\n'
                          'De ${pickupPlaceLabel(item)}\n'
                          'À ${deliveryPlaceLabel(item)}\n'
                          'Affecté le ${courierDate(item['assigned_at'])}',
                        ),
                        isThreeLine: true,
                        trailing: _actions(item, status),
                      ),
                      if (status != 'DELIVERED' && item['package_id'] != null)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: AddressPhotosButton(
                                packageId: item['package_id'].toString()),
                          ),
                        ),
                      if (status == 'ACCEPTED' ||
                          status == 'PICKED_UP' ||
                          status == 'IN_TRANSIT')
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: TextButton.icon(
                              onPressed: () => _reportIssue(item),
                              icon: const Icon(Icons.report_problem_outlined,
                                  color: Color(0xFFE5322D)),
                              label: const Text('Livraison impossible',
                                  style: TextStyle(color: Color(0xFFE5322D))),
                            ),
                          ),
                        ),
                      if ((_cashToCollect['${item['package_id']}'] ?? 0) > 0)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFF3E0),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '💵 À encaisser : ${fcfaText(_cashToCollect['${item['package_id']}'])} '
                            '(espèces ou Mobile Money) avant de remettre le colis.',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                      if (shopAddress.isNotEmpty || hasDeliveryDestination)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (shopAddress.isNotEmpty) ...[
                                Text('Retrait : $shopAddress'),
                                if (shopPhone.isNotEmpty)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton.icon(
                                      onPressed: () => _call(shopPhone),
                                      icon: const Icon(Icons.call_outlined),
                                      label: Text('Appeler la boutique · $shopPhone'),
                                    ),
                                  ),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () => _openDirections(
                                      address: shopAddress,
                                    ),
                                    icon: const Icon(Icons.store_outlined),
                                    label: const Text('Itinéraire vers la boutique'),
                                  ),
                                ),
                              ],
                              if (hasDeliveryDestination) ...[
                                Text(
                                  'Livraison : ${deliveryAddress.isEmpty
                                          ? 'Position GPS disponible'
                                          : deliveryAddress}',
                                ),
                                if (recipientName.isNotEmpty)
                                  Text('Destinataire : $recipientName'),
                                if (recipientPhone.isNotEmpty)
                                  Align(
                                    alignment: Alignment.centerLeft,
                                    child: TextButton.icon(
                                      onPressed: () => _call(recipientPhone),
                                      icon: const Icon(Icons.call_outlined),
                                      label: Text('Appeler le client · $recipientPhone'),
                                    ),
                                  ),
                                Align(
                                  alignment: Alignment.centerLeft,
                                  child: TextButton.icon(
                                    onPressed: () => _openDirections(
                                      address: deliveryAddress,
                                      latitude: deliveryLatitude,
                                      longitude: deliveryLongitude,
                                    ),
                                    icon: const Icon(Icons.directions_outlined),
                                    label: const Text('Itinéraire vers le client'),
                                  ),
                                ),
                              ],
                            ],
                          ),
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

  Widget _actions(
    Map<String, dynamic> item,
    String? status,
  ) {
    if (status == 'ASSIGNED') {
      return FilledButton(
        onPressed: _busy ? null : () => _action(item, 'accept'),
        child: const Text('Accepter'),
      );
    }

    if (status == 'ACCEPTED') {
      return FilledButton.tonal(
        onPressed: _busy ? null : () => _action(item, 'pickup'),
        child: const Text('Photo + retrait'),
      );
    }

    if (status == 'PICKED_UP') {
      return FilledButton.tonal(
        onPressed: _busy ? null : () => _action(item, 'start'),
        child: const Text('Démarrer'),
      );
    }

    if (status == 'IN_TRANSIT') {
      return FilledButton(
        onPressed: _busy ? null : () => _action(item, 'deliver'),
        child: const Text('Livrer le colis'),
      );
    }

    return const Icon(Icons.check_circle_outline);
  }
}


/// Historique du livreur : livraisons terminées et annulées.
class _CourierHistory extends ConsumerStatefulWidget {
  const _CourierHistory();

  @override
  ConsumerState<_CourierHistory> createState() => _CourierHistoryState();
}

class _CourierHistoryState extends ConsumerState<_CourierHistory> {
  late final Future<List<Map<String, dynamic>>> _future = _load();

  Future<List<Map<String, dynamic>>> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return const [];
    final rows = await client.rpc('get_courier_dashboard');
    return [
      if (rows is List)
        for (final row in rows)
          if (row is Map) Map<String, dynamic>.from(row),
    ].where((r) {
      final status = r['status']?.toString();
      return status == 'DELIVERED' || status == 'RETURNED';
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<Map<String, dynamic>>>(
      future: _future,
      builder: (context, snapshot) {
        final rows = snapshot.data;
        if (rows == null || rows.isEmpty) return const SizedBox.shrink();
        return Card(
          child: ExpansionTile(
            leading: const Icon(Icons.history),
            title: Text('Historique · ${rows.length} livraison${rows.length > 1 ? 's' : ''}'),
            children: [
              for (final row in rows.take(30))
                ListTile(
                  dense: true,
                  title: Text(
                    '${row['shop_name'] ?? 'Boutique'} · ${shortPackageCode(row['package_id']?.toString())}',
                  ),
                  subtitle: Text(
                      '${courierStatusLabel(row['status']?.toString())} · ${courierDate(row['assigned_at'])}'),
                ),
            ],
          ),
        );
      },
    );
  }
}


/// Courses livrées aujourd'hui et ce mois-ci (frais de livraison avant tout partage avec la plateforme).
class _DeliveriesSummaryCard extends ConsumerStatefulWidget {
  const _DeliveriesSummaryCard();

  @override
  ConsumerState<_DeliveriesSummaryCard> createState() =>
      _DeliveriesSummaryCardState();
}

class _DeliveriesSummaryCardState
    extends ConsumerState<_DeliveriesSummaryCard> {
  late final Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    final client = ref.read(supabaseProvider);
    if (client == null) return null;
    final rows = await client.rpc('courier_deliveries_summary');
    if (rows is List && rows.isNotEmpty && rows.first is Map) {
      return Map<String, dynamic>.from(rows.first as Map);
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null) return const SizedBox.shrink();
        return Card(
          child: ListTile(
            leading: const Icon(Icons.local_shipping_outlined),
            title: Text(deliveriesSummaryLine(data)),
            subtitle: const Text(
              'Nombre de courses livrées. Votre prix est celui que vous fixez.',
            ),
          ),
        );
      },
    );
  }
}

/// Interrupteur disponible / hors ligne : hors ligne, plus aucune mission n'est proposée.
class _AvailabilityCard extends ConsumerStatefulWidget {
  const _AvailabilityCard();

  @override
  ConsumerState<_AvailabilityCard> createState() => _AvailabilityCardState();
}

class _AvailabilityCardState extends ConsumerState<_AvailabilityCard> {
  bool? _available;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await ref.read(supabaseProvider)?.rpc('courier_is_available');
      if (mounted) setState(() => _available = r == true);
    } catch (_) {
      if (mounted) setState(() => _available = null);
    }
  }

  Future<void> _set(bool value) async {
    setState(() => _busy = true);
    try {
      await ref
          .read(supabaseProvider)
          ?.rpc('courier_set_available', params: {'p_available': value});
      if (mounted) setState(() => _available = value);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Changement impossible pour le moment.')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final available = _available;
    if (available == null) return const SizedBox.shrink();
    return Card(
      child: SwitchListTile(
        value: available,
        onChanged: _busy ? null : _set,
        title: Text(available ? 'Je suis disponible' : 'Je suis hors ligne'),
        subtitle: Text(available
            ? 'Les nouvelles missions vous sont proposées.'
            : 'Aucune nouvelle mission ne vous est proposée. Vos missions en cours continuent.'),
        secondary: Icon(
          available ? Icons.circle : Icons.circle_outlined,
          color: available ? const Color(0xFF1A9A3C) : const Color(0xFF8C8C8C),
        ),
      ),
    );
  }
}


/// Bandeau affiché quand le réseau manque : les missions affichées sont les dernières connues.
class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({this.since});

  final DateTime? since;

  @override
  Widget build(BuildContext context) {
    String two(int v) => v.toString().padLeft(2, '0');
    final time = since == null ? '' : ' (dernière mise à jour ${two(since!.hour)}:${two(since!.minute)})';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF3E0),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        'Pas de connexion : ces missions sont les dernières connues$time. Les actions reprendront avec le réseau.',
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Moyenne des notes laissées par les clients.
class _CourierRatingCard extends ConsumerStatefulWidget {
  const _CourierRatingCard();

  @override
  ConsumerState<_CourierRatingCard> createState() => _CourierRatingCardState();
}

class _CourierRatingCardState extends ConsumerState<_CourierRatingCard> {
  late final Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    try {
      final rows = await ref.read(supabaseProvider)?.rpc('courier_my_rating');
      if (rows is List && rows.isNotEmpty && rows.first is Map) {
        return Map<String, dynamic>.from(rows.first as Map);
      }
    } catch (_) {}
    return null;
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snapshot) {
        final row = snapshot.data;
        final total = (row?['total'] as num?)?.toInt() ?? 0;
        if (row == null || total == 0) return const SizedBox.shrink();
        return Card(
          child: ListTile(
            leading: const Icon(Icons.star, color: Color(0xFFF5A623)),
            title: Text('Note moyenne : ${row['average']} / 5'),
            subtitle: Text('$total avis de clients'),
          ),
        );
      },
    );
  }
}
