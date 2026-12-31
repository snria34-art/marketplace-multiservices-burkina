import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';

import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/format/fcfa_text.dart';
import '../../../core/format/input_parse.dart';
import '../../../core/location/device_location_service.dart';
import '../../../core/notifications/push_notification_service.dart';
import '../../../core/providers/repository_providers.dart';
import '../../../core/security/personal_code.dart';
import '../../../core/widgets/account_session_action_button.dart';
import '../data/courier_repository.dart';
import 'available_missions_sheet.dart';
import 'address_photos_button.dart';
import 'courier_company_section.dart';
import 'courier_market_section.dart';
import 'courier_labels.dart';
import 'delivery_scan_page.dart';
import 'courier_map.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/format/error_text.dart';
import '../../../core/media/safe_media_picker.dart';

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
  // Change à chaque actualisation : les courses du marché et d'entreprise se rechargent aussi.
  int _refreshTick = 0;
  // Photo de preuve prise juste avant que le téléphone ferme l'App (mémoire
  // pleine) : proposée à la prochaine étape au lieu de la perdre.
  XFile? _recoveredPhoto;

  @override
  void initState() {
    super.initState();
    _future = _load();
    _restoreLostPhoto();
    // Actualisation douce : les missions confiées par l'équipe apparaissent seules.
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || _busy) return;
      setState(() => _future = _load());
    });
  }

  Future<void> _restoreLostPhoto() async {
    final files = await retrieveLostImages();
    if (!mounted || files.isEmpty) return;
    setState(() => _recoveredPhoto = files.last);
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      const SnackBar(
        content: Text(
          'Photo retrouvée après la fermeture de l’App : elle vous sera '
          'proposée à l’étape suivante (retrait, livraison ou retour).',
        ),
      ),
    );
  }

  /// Photo de preuve : la photo retrouvée si le livreur la garde, sinon
  /// l'appareil photo.
  Future<XFile?> _evidencePhoto() async {
    final recovered = _recoveredPhoto;
    if (recovered != null) {
      final use = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Utiliser la photo retrouvée ?'),
          content: const Text(
            'Le téléphone a fermé l’App pendant la dernière photo. '
            'Elle a été gardée : est-ce la photo de ce colis ?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Reprendre une photo'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Utiliser'),
            ),
          ],
        ),
      );
      if (!mounted || use == null) return null;
      setState(() => _recoveredPhoto = null);
      if (use) return recovered;
    }
    return pickImageSafely(
      source: ImageSource.camera,
      imageQuality: 75,
      maxWidth: 1600,
    );
  }

  Future<List<Map<String, dynamic>>> _load() async {
    _refreshTick++;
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

      // Android : service au premier plan, « Pendant l'utilisation » suffit.
      final permissionText = DeviceLocationService.trackingRequiresAlways()
          ? 'Pour cela, le téléphone demandera l’autorisation de localisation '
              '« Toujours ».'
          : 'Le téléphone demandera l’autorisation de localisation « Pendant '
              'l’utilisation de l’application » : elle suffit, une notification '
              'reste affichée pendant le suivi.';
      final accepted = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Partager votre position'),
          content: Text(
            'Pendant une mission active, votre position GPS sera transmise '
            'régulièrement pour permettre au client de suivre la livraison. '
            'Le suivi peut continuer lorsque l’application est en arrière-plan. '
            '$permissionText '
            'Vous pouvez arrêter le partage à tout '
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
          content: Text('Localisation indisponible. ${friendlyError(error)}'),
          // Disparaît seul : ne reste pas affiché sur les autres écrans.
          persist: false,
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
      'return' => 'Rapporter ce colis à la boutique ?',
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
        await repo.accept(
            (assignment['assignment_id'] ?? assignment['id']).toString());
      } else if (action == 'pickup') {
        final pickupEvidenceConfirmed = await _confirmEvidenceCapture(
          'Photographiez uniquement l’article remis par le vendeur. Évitez tout visage et toute donnée personnelle.',
        );
        if (!mounted || !pickupEvidenceConfirmed) return;
        final photo = await _evidencePhoto();
        if (!mounted || photo == null) return;
        await repo.uploadEvidence(
          packageId: packageId,
          file: photo,
          evidenceType: 'PICKUP',
        );
        if (!mounted) return;
        var confirmed = false;
        while (!confirmed) {
          final code = await _askCode('Code de retrait (donné par le vendeur)', 6);
          if (!mounted || code == null) return;
          confirmed = await repo.confirmPickup(packageId: packageId, pickupCode: code);
          if (!mounted) return;
          if (!confirmed) _showWrongCode();
        }
      } else if (action == 'start') {
        await repo.start(packageId);
      } else if (action == 'return') {
        final returnEvidenceConfirmed = await _confirmEvidenceCapture(
          'Photographiez le colis rendu à la boutique. Évitez tout visage et toute donnée personnelle.',
        );
        if (!mounted || !returnEvidenceConfirmed) return;
        final photo = await _evidencePhoto();
        if (!mounted || photo == null) return;
        await repo.uploadEvidence(
          packageId: packageId,
          file: photo,
          evidenceType: 'RETURN',
        );
        if (!mounted) return;
        await repo.returnToShop(packageId);
      } else if (action == 'deliver') {
        final deliveryEvidenceConfirmed = await _confirmEvidenceCapture(
          'Photographiez le colis déposé ou remis. Ne photographiez pas le visage du client sans son accord.',
        );
        if (!mounted || !deliveryEvidenceConfirmed) return;
        final photo = await _evidencePhoto();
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
            SnackBar(
              content: Text(
                'Colis déposé au point relais ${relay['name']}, en attente de confirmation du relais. '
                'Votre gain sera enregistré après sa confirmation.',
              ),
            ),
          );
        } else {
          // Le client montre son code QR (à usage unique) : le livreur le scanne.
          final delivered = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => DeliveryScanPage(packageId: packageId),
            ),
          );
          if (!mounted || delivered != true) return;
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
    String? errorText;
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setLocal) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: length,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) {
              if (errorText != null) setLocal(() => errorText = null);
            },
            decoration: InputDecoration(
              labelText: 'Code à $length chiffres',
              errorText: errorText,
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
                final value = controller.text.replaceAll(RegExp(r'\D'), '');
                if (value.length == length) {
                  Navigator.pop(dialogContext, value);
                } else {
                  setLocal(() => errorText = 'Le code doit avoir $length chiffres.');
                }
              },
              child: const Text('Confirmer'),
            ),
          ],
        ),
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
    if (packageId == null || _busy) return;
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
    if (send != true || !mounted || _busy) return;
    setState(() => _busy = true);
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
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(deliveryIssueError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _release(Map<String, dynamic> item) async {
    final repo = ref.read(courierRepositoryProvider);
    final assignmentId = (item['assignment_id'] ?? item['id'])?.toString();
    if (repo == null || assignmentId == null || _busy) return;
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Rendre cette mission ?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Vous n’avez pas encore pris le colis : la mission sera proposée '
              'aux autres livreurs et l’équipe sera prévenue.',
            ),
            TextField(
              controller: reason,
              maxLength: 300,
              decoration: const InputDecoration(
                labelText: 'Pourquoi ? (facultatif)',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: const Text('Garder la mission'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialog, true),
            child: const Text('Rendre'),
          ),
        ],
      ),
    );
    final text = reason.text.trim();
    reason.dispose();
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await repo.release(assignmentId, reason: text.isEmpty ? null : text);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Mission rendue. Elle est proposée aux autres livreurs.')),
      );
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(courierActionError(error))),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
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
                const _AlertsCard(),
                const _AvailabilityCard(),
                const _CourierProfileCard(),
                const _CourierRatingCard(),
                const _EarningsCard(),
                const _CashCard(),
                CourierCompanySection(refreshTick: _refreshTick),
                CourierMarketSection(refreshTick: _refreshTick),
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
                    const _AlertsCard(),
                    const _AvailabilityCard(),
                    const _CourierProfileCard(),
                    const _CourierRatingCard(),
                    const _EarningsCard(),
                    const _CashCard(),
                    CourierCompanySection(refreshTick: _refreshTick),
                    CourierMarketSection(refreshTick: _refreshTick),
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
                          '${courierStatusLabel(status)}'
                          '${courierGainLabel(item) == null ? '' : ' · ${courierGainLabel(item)}'}\n'
                          'De ${pickupPlaceLabel(item)}\n'
                          'À ${deliveryPlaceLabel(item)}\n'
                          '${wishedDeliveryLabel(item) == null ? '' : '${wishedDeliveryLabel(item)}\n'}'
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
                                  color: AppColors.red),
                              label: const Text('Livraison impossible',
                                  style: TextStyle(color: AppColors.red)),
                            ),
                          ),
                        ),
                      if (missionReleasable(status))
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 8),
                            child: TextButton.icon(
                              onPressed: _busy ? null : () => _release(item),
                              icon: const Icon(Icons.undo),
                              label: const Text('Rendre la mission'),
                            ),
                          ),
                        ),
                      if (missionIssueLabel(item) != null)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.yellowSoft,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            missionIssueLabel(item)!,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      if ((_cashToCollect['${item['package_id']}'] ?? 0) > 0)
                        Container(
                          width: double.infinity,
                          margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: AppColors.yellowSoft,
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

    if (missionReturnOrdered(item) &&
        (status == 'PICKED_UP' || status == 'IN_TRANSIT')) {
      return FilledButton(
        onPressed: _busy ? null : () => _action(item, 'return'),
        child: const Text('Rapporté à la boutique'),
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


/// Gains du livreur : frais de livraison payés par les clients pour ses colis.
class _EarningsCard extends ConsumerStatefulWidget {
  const _EarningsCard();

  @override
  ConsumerState<_EarningsCard> createState() => _EarningsCardState();
}

class _EarningsCardState extends ConsumerState<_EarningsCard> {
  late final Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) return null;
    try {
      return await repo.earnings();
    } catch (_) {
      return null;
    }
  }

  void _openDetails(Map<String, dynamic> data) {
    final recent = [
      for (final r in (data['recent'] is List ? data['recent'] as List : const []))
        if (r is Map) Map<String, dynamic>.from(r),
    ];
    final company = num.tryParse('${data['company_month_amount']}') ?? 0;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (sheet) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheet).size.height * 0.8,
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              const Text('Mes gains',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text('À recevoir : ${fcfaText(data['pending_amount'])}'),
              Text('Déjà payé : ${fcfaText(data['paid_amount'])}'),
              if (company > 0)
                Text('Courses d’entreprise ce mois : ${fcfaText(company)} '
                    '(payées par l’entreprise)'),
              const SizedBox(height: 8),
              const Text(
                'Chaque livraison terminée vous rapporte les frais de livraison '
                'payés par le client pour ce colis. L’équipe vous paie, puis '
                'la ligne passe à « Payé ».',
                style: TextStyle(fontSize: 12.5),
              ),
              const Divider(),
              if (recent.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Text('Aucune livraison terminée pour l’instant.'),
                ),
              for (final r in recent)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${r['shop_name'] ?? 'Boutique'} · '
                      'Colis ${shortPackageCode(r['package_id']?.toString())}'),
                  subtitle: Text('${courierDate(r['created_at'])} · ${earningStatusLabel(r)}'),
                  trailing: Text(fcfaText(r['amount']),
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
      ),
    );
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
            leading: const Icon(Icons.account_balance_wallet_outlined),
            title: const Text('Mes gains'),
            subtitle: Text(earningsSummaryText(data)),
            isThreeLine: true,
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _openDetails(data),
          ),
        );
      },
    );
  }
}

/// Zone, téléphone et numéro Mobile Money du livreur, modifiables.
class _CourierProfileCard extends ConsumerStatefulWidget {
  const _CourierProfileCard();

  @override
  ConsumerState<_CourierProfileCard> createState() => _CourierProfileCardState();
}

class _CourierProfileCardState extends ConsumerState<_CourierProfileCard> {
  late Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) return null;
    try {
      return await repo.profile();
    } catch (_) {
      return null;
    }
  }

  Future<void> _save(Future<void> Function(CourierRepository repo) action, String done) async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) return;
    try {
      await action(repo);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      setState(() => _future = _load());
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(courierProfileError(error))));
    }
  }

  Future<void> _editContact(Map<String, dynamic> data) async {
    final zone = TextEditingController(text: data['zone']?.toString() ?? '');
    final phone = TextEditingController(text: data['phone']?.toString() ?? '');
    String? zoneError;
    String? phoneError;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Ma zone et mon téléphone'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: zone,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: 'Zone (ville, secteur ou quartier)',
                  errorText: zoneError,
                ),
              ),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: 'Téléphone',
                  helperText: phoneHelpText,
                  errorText: phoneError,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                final zoneOk = zone.text.trim().length >= 2;
                final phoneOk = normalizeBurkinaPhone(phone.text) != null;
                if (zoneOk && phoneOk) {
                  Navigator.pop(d, true);
                } else {
                  setLocal(() {
                    zoneError = zoneOk ? null : 'Indiquez votre zone (2 caractères au moins).';
                    phoneError = phoneOk ? null : phoneHelpText;
                  });
                }
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    final z = zone.text.trim();
    final p = normalizeBurkinaPhone(phone.text) ?? phone.text.trim();
    zone.dispose();
    phone.dispose();
    if (ok != true || !mounted) return;
    await _save((repo) => repo.updateContact(zone: z, phone: p), 'Zone et téléphone enregistrés.');
  }

  Future<void> _editPayout(Map<String, dynamic> data) async {
    var provider = payoutProviders.containsKey(data['payout_provider'])
        ? data['payout_provider'].toString()
        : 'ORANGE_MONEY';
    final phone = TextEditingController(
        text: data['payout_phone']?.toString() ?? data['phone']?.toString() ?? '');
    String? phoneError;
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setLocal) => AlertDialog(
          title: const Text('Recevoir mes gains'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DropdownButtonFormField<String>(
                initialValue: provider,
                decoration: const InputDecoration(labelText: 'Mobile Money'),
                items: [
                  for (final e in payoutProviders.entries)
                    DropdownMenuItem(value: e.key, child: Text(e.value)),
                ],
                onChanged: (v) => setLocal(() => provider = v ?? provider),
              ),
              TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: InputDecoration(
                  labelText: 'Numéro du compte',
                  helperText: phoneHelpText,
                  errorText: phoneError,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'L’équipe vous paie sur ce numéro. Vérifiez qu’il est bien à votre nom.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Annuler')),
            FilledButton(
              onPressed: () {
                if (normalizeBurkinaPhone(phone.text) != null) {
                  Navigator.pop(d, true);
                } else {
                  setLocal(() => phoneError = phoneHelpText);
                }
              },
              child: const Text('Enregistrer'),
            ),
          ],
        ),
      ),
    );
    final p = normalizeBurkinaPhone(phone.text) ?? phone.text.trim();
    phone.dispose();
    if (ok != true || !mounted) return;
    // Remplacer un numéro déjà enregistré : code personnel (vérifié aussi par le serveur).
    final current = data['payout_phone']?.toString() ?? '';
    final changing = current.isNotEmpty &&
        (current != p || data['payout_provider']?.toString() != provider);
    if (changing &&
        !await confirmWithPersonalCode(context, ref,
            reason: 'Confirmez le nouveau numéro qui recevra vos gains.')) {
      return;
    }
    if (!mounted) return;
    await _save((repo) => repo.setPayout(provider: provider, phone: p), 'Numéro Mobile Money enregistré.');
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        if (data == null || data.isEmpty) return const SizedBox.shrink();
        final payout = payoutLabel(data);
        return Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.place_outlined),
                title: Text('Zone : ${data['zone'] ?? '-'}'),
                subtitle: Text('Téléphone : ${data['phone'] ?? '-'}'),
                trailing: TextButton(
                  onPressed: () => _editContact(data),
                  child: const Text('Modifier'),
                ),
              ),
              ListTile(
                leading: Icon(Icons.phone_android,
                    color: payout == null ? AppColors.red : null),
                title: Text(payout == null
                    ? 'Ajoutez votre numéro Mobile Money'
                    : 'Gains payés sur : $payout'),
                subtitle: payout == null
                    ? const Text('Il sert à vous payer vos gains.')
                    : null,
                trailing: TextButton(
                  onPressed: () => _editPayout(data),
                  child: Text(payout == null ? 'Ajouter' : 'Modifier'),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Argent encaissé auprès des clients (paiement à la livraison) et pas encore remis.
class _CashCard extends ConsumerStatefulWidget {
  const _CashCard();

  @override
  ConsumerState<_CashCard> createState() => _CashCardState();
}

class _CashCardState extends ConsumerState<_CashCard> {
  late final Future<Map<String, dynamic>?> _future = _load();

  Future<Map<String, dynamic>?> _load() async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) return null;
    try {
      return await repo.cashToRemit();
    } catch (_) {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map<String, dynamic>?>(
      future: _future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final text = data == null ? null : cashToRemitText(data);
        if (text == null) return const SizedBox.shrink();
        final late = data!['overdue'] == true;
        return Card(
          color: late ? AppColors.dangerSoft : AppColors.yellowSoft,
          child: ListTile(
            leading: Icon(Icons.payments_outlined,
                color: late ? AppColors.red : null),
            title: const Text('Argent à remettre'),
            subtitle: Text(text),
          ),
        );
      },
    );
  }
}

/// Prévient le livreur quand les alertes de mission n'arrivent sur aucun téléphone.
class _AlertsCard extends ConsumerStatefulWidget {
  const _AlertsCard();

  @override
  ConsumerState<_AlertsCard> createState() => _AlertsCardState();
}

class _AlertsCardState extends ConsumerState<_AlertsCard> {
  late Future<int?> _future = _load();
  bool _working = false;

  Future<int?> _load() async {
    final repo = ref.read(courierRepositoryProvider);
    if (repo == null) return null;
    try {
      return await repo.activePushDevices();
    } catch (_) {
      return null;
    }
  }

  Future<void> _enable() async {
    final client = ref.read(supabaseProvider);
    if (client == null || _working) return;
    setState(() => _working = true);
    try {
      await PushNotificationService.instance.initialize(client);
      final count = await _load();
      if ((count ?? 0) == 0) {
        await PushNotificationService.instance.openSystemNotificationSettings();
      }
    } catch (_) {
      // Les réglages du téléphone restent le dernier recours.
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _future = _load();
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<int?>(
      future: _future,
      builder: (context, snapshot) {
        final count = snapshot.data;
        if (count == null || count > 0) return const SizedBox.shrink();
        return Card(
          color: AppColors.yellowSoft,
          child: ListTile(
            leading: const Icon(Icons.notifications_off_outlined,
                color: AppColors.red),
            title: const Text('Les alertes de mission sont coupées'),
            subtitle: Text(kIsWeb
                ? 'Sur le site, aucune alerte n’arrive. Installez l’app Android '
                    'et connectez-vous pour être prévenu des nouvelles missions.'
                : 'Aucun téléphone ne reçoit vos alertes. Touchez « Activer » '
                    'et autorisez les notifications.'),
            isThreeLine: true,
            trailing: kIsWeb
                ? null
                : FilledButton(
                    onPressed: _working ? null : _enable,
                    child: Text(_working ? '…' : 'Activer'),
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
          color: available ? AppColors.green : AppColors.textMuted,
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
        color: AppColors.yellowSoft,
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
            leading: const Icon(Icons.star, color: AppColors.star),
            title: Text('Note moyenne : ${row['average']} / 5'),
            subtitle: Text('$total avis de clients'),
          ),
        );
      },
    );
  }
}
